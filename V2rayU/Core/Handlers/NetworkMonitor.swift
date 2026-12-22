//
//  NetworkMonitor.swift
//  V2rayU
//
//  监听网络路径变化（切换 Wi-Fi / 插拔网线 / 网络中断恢复）。
//  TUN 模式下, 物理默认接口/网关变化会使 sing-box 已建立的路由失效 → 整体断网。
//  本监听器在网络变化后(去抖)触发 TunHandler.rebuildAfterNetworkChange, 重建 TUN。
//

import Foundation
import Network
import SystemConfiguration

struct PhysicalNetwork: Equatable, Sendable {
    let service: String
    let interface: String
    let addresses: [String]
    let gateway: String
    let dhcpDns: String?

    static let global = "State:/Network/Global/IPv4"
    static let pattern = "State:/Network/Service/[^/]+/(IPv4|DHCP)"

    static func current() -> PhysicalNetwork? {
        guard let values = SCDynamicStoreCopyMultiple(nil, [global] as CFArray, [pattern] as CFArray) as? [String: [String: Any]] else { return nil }
        return snapshot(values)
    }

    static func snapshot(_ values: [String: [String: Any]]) -> PhysicalNetwork? {
        let primary = values[global]?["PrimaryService"] as? String
        var candidates = [PhysicalNetwork]()
        for (key, fields) in values where key.hasSuffix("/IPv4") && key.hasPrefix("State:/Network/Service/") {
            guard let name = fields["InterfaceName"] as? String, name.hasPrefix("en") || name.hasPrefix("bridge"),
                  let addresses = fields["Addresses"] as? [String], !addresses.isEmpty,
                  let router = fields["Router"] as? String, !router.isEmpty else { continue }
            let service = String(key.split(separator: "/")[3])
            let data = values["State:/Network/Service/\(service)/DHCP"]?["Option_6"] as? Data
            let dns = data.flatMap { bytes in
                bytes.count >= 4 ? bytes.prefix(4).map(String.init).joined(separator: ".") : nil
            }
            let network = PhysicalNetwork(service: service, interface: name, addresses: addresses.sorted(), gateway: router, dhcpDns: dns)
            if service == primary { return network }
            candidates.append(network)
        }
        return candidates.count == 1 ? candidates.first : nil
    }
}

actor NetworkMonitor {
    static let shared = NetworkMonitor()

    private var monitor: NWPathMonitor?
    private var started = false
    private var store: SCDynamicStore?
    private var baseline: PhysicalNetwork?
    private var pendingPathChange = false
    private var recovered = false

    // 基线: 用于判断"是否真的发生了变化", 避免首次/抖动误触发
    private var hasBaseline = false
    private var lastInterfaceKey = ""
    private var wasSatisfied = false
    /// 启动时网络尚未就绪（开机自启时常见）: TUN 模式下 xray 启动时取不到物理网卡, 未绑定;
    /// 网络首次就绪时需重建一次, 不能只当作基线。
    private var startedOffline = false

    // 去抖任务: 网络切换瞬间会有多次回调, 合并为一次重建
    private var debounceTask: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true

        let queue = DispatchQueue(label: "net.yanue.V2rayU.networkMonitor")
        store = SCDynamicStoreCreate(nil, "V2rayU" as CFString, { _, _, _ in
            Task { await NetworkMonitor.shared.serviceChanged() }
        }, nil)
        if let store {
            SCDynamicStoreSetNotificationKeys(store, [PhysicalNetwork.global] as CFArray, [PhysicalNetwork.pattern] as CFArray)
            SCDynamicStoreSetDispatchQueue(store, queue)
        }
        let m = NWPathMonitor()
        monitor = m
        m.pathUpdateHandler = { [weak self] path in
            // pathUpdateHandler 在专用队列回调, 转入 actor 串行处理
            Task { await self?.handlePath(path) }
        }
        m.start(queue: queue)
        logger.info("NetworkMonitor started")
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
        store = nil
        baseline = nil
        recovered = false
        pendingPathChange = false
        monitor?.cancel()
        monitor = nil
        started = false
        hasBaseline = false
        startedOffline = false
        wasSatisfied = false
        lastInterfaceKey = ""
    }

    private func handlePath(_ path: NWPath) async {
        guard started else { return }
        if path.status != .satisfied {
            debounceTask?.cancel()
            // 网络中断中: 记录状态, 等待恢复后再处理
            wasSatisfied = false
            if !hasBaseline { startedOffline = true }
            return
        }

        let key = Self.interfaceKey(path)

        // 首次建立基线, 不触发重建(避免启动即重启); 但启动时离线、此刻首次就绪时需重建一次
        if !hasBaseline {
            hasBaseline = true
            baseline = PhysicalNetwork.current()
            lastInterfaceKey = key
            wasSatisfied = true
            if startedOffline {
                startedOffline = false
                recovered = true
                pendingPathChange = true
                logger.info("NetworkMonitor: network became ready after offline start, schedule rebuild probe")
                scheduleRebuild()
            }
            return
        }

        pendingPathChange = pendingPathChange || !wasSatisfied || key != lastInterfaceKey
        let cameBack = !wasSatisfied
        lastInterfaceKey = key
        wasSatisfied = true
        if cameBack, !(await V2rayLaunch.shared.isBusy) { recovered = true }
        scheduleRebuild()
    }

    private func serviceChanged() {
        guard started, hasBaseline, wasSatisfied else { return }
        scheduleRebuild()
    }

    private func scheduleRebuild() {
        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, wasSatisfied else { return }
            var network = PhysicalNetwork.current()
            if network == nil || (baseline?.dhcpDns != nil && network?.dhcpDns == nil) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, wasSatisfied else { return }
                network = PhysicalNetwork.current()
            }
            let tun = await MainActor.run { AppState.shared.runMode == .tun }
            let pending = await TunHandler.shared.waitingForNetwork
            guard !Task.isCancelled else { return }
            let changed = tun ? (pending || recovered || network != baseline) : pendingPathChange
            baseline = network
            recovered = false
            pendingPathChange = false
            guard changed else { return }
            debounceTask = nil
            await TunHandler.shared.rebuildAfterNetworkChange(reason: "network change")
        }
    }

    /// 用"首选接口 + 可用接口集合"作为标识, 判断网络是否变化。
    /// 首选接口单独计入: 同时连着 Wi-Fi 和有线时切换默认出口, 接口集合不变但首选接口变了,
    /// TUN 模式下 xray 绑定的网卡名需随之重建。
    /// 过滤掉 utun/lo（TUN 和 loopback 接口变化不应触发重建）
    private static func interfaceKey(_ path: NWPath) -> String {
        let physical = path.availableInterfaces.filter { !$0.name.hasPrefix("utun") && $0.name != "lo0" }
        let primary = physical.first.map { "\($0.type):\($0.name)" } ?? ""
        let all = physical.map { "\($0.type):\($0.name)" }.sorted().joined(separator: ",")
        return "primary=\(primary)|\(all)"
    }
}

