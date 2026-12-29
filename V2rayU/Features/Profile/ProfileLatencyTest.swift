//
//  ProfileLatencyTest.swift
//  V2rayU
//
//  Created by yanue on 2025/9/21.
//
import Foundation

let NOTIFY_UPDATE_LATENCY_TEST = Notification.Name(rawValue: "NOTIFY_UPDATE_LATENCY_TEST")

actor LatencyTestRunner {
    static let shared = LatencyTestRunner()

    private(set) var inPing: Bool = false
    /// 每轮测速的编号; 结束后的延迟清理只在期间没有开始新一轮时执行
    private var runID = 0

    private var totalCount = 0
    private var finishedCount = 0

    private func localized(_ label: LanguageLabel, _ arguments: CVarArg...) async -> String {
        let format = await MainActor.run { LanguageManager.shared.localizedString(label.rawValue) }
        if arguments.isEmpty { return format }
        return String(format: format, arguments: arguments)
    }

    func runAll() async {
        guard !inPing else {
            logger.info("Ping is already running.")
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingAlreadyRunning))
            return
        }
        inPing = true
        killAllPing()

        let items = ProfileStore.shared.fetchAll()
        guard !items.isEmpty else {
            logger.info("No items to ping.")
            inPing = false
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingNoNodes))
            return
        }

        logger.info("Ping started.")
        NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingStartAll))
        await pingTaskGroup(items: items)
    }

    // MARK: - Fix 1: 改为 async func，避免在 closure 内跨 actor 边界访问 self

    private func pingTaskGroup(items: [ProfileEntity]) async {
        // MARK: - Fix 6: pingOne 也需要设置 inPing，统一通过此函数

        runID += 1
        let currentRun = runID
        finishedCount = 0
        totalCount = items.count
        await refreshProgress()
        let maxPublishers = await AppSettings.shared.safeLatencyTestConcurrency

        // 替代 Combine flatMap(maxPublishers:) + withCheckedContinuation，
        // checked continuation 在 main queue 上恢复时触发了 actor 执行器检查失败（SIGABRT）。
        // TaskGroup 直接使用结构化并发，无此问题。
        await withTaskGroup(of: Void.self) { group in
            var count = 0
            for item in items {
                if count >= maxPublishers {
                    await group.next()
                }
                count += 1
                group.addTask {
                    NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: "Ping-start: \(item.remark)")
                    await self.pingEachServer(item: item)
                }
            }
        }

        NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: "Ping-all-done\n")
        logger.info("Ping completed")
        await AppMenuManager.shared.refreshServerItems()

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2000000000)
            await self?.cleanUp(after: currentRun)
        }
    }

    /// 清理测速残留的核心进程; 这 2 秒内若已开始新一轮(如 runOne 结束后紧接着测下一个), 不能杀掉新一轮的进程
    private func cleanUp(after run: Int) async {
        guard run == runID else { return }
        killAllPing()
        await AppMenuManager.shared.refreshPingTip(pingTip: "")
        setInPingFalse()
    }

    private func setInPingFalse() {
        logger.info("setInPingFalse")
        inPing = false
    }

    private func refreshProgress() async {
        await AppMenuManager.shared.refreshPingTip(pingTip: " - " + String(localized: .Testing) + "(\(finishedCount)/\(totalCount))")
    }

    private func pingEachServer(item: ProfileEntity) async {
        do {
            let speed: Int
            if await InUseWireGuard.check(item) {
                speed = await InUseWireGuard.pingThroughRunningCore(item)
            } else {
                speed = try await ProfileLatencyTest(uuid: item.uuid).run()
            }
            let result = speed >= 0 ? "Ping-done: \(item.remark) - \(speed) ms" : "Ping-fail: \(item.remark)"
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: result)
        } catch {
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: "Ping-fail: \(item.remark) - \(error.localizedDescription)")
        }
        finishedCount += 1
        await refreshProgress()
    }

    // MARK: - Fix 6: pingOne 检查 inPing 状态，防止与 run() 并发

    func runOne(item: ProfileEntity) async {
        guard !inPing else {
            logger.info("Ping is already running, skip pingOne.")
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingSingleAlreadyRunning))
            return
        }
        inPing = true
        defer { setInPingFalse() }
        NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingStartNode))
        await pingTaskGroup(items: [item])
    }
}

actor ProfileLatencyTest {
    private let uuid: String
    private let store: ProfileStore
    private var item: ProfileEntity = ProfileEntity()
    private let jsonFile: String
    private var bindPort: UInt16 = 0
    /// 测速用的 latency-in SOCKS 入站端口
    private var latencyPort: UInt16 = 0
    private var coreType: CoreType = .XrayCore

    private var serverIpCache: [String: String] = [:]

    init(uuid: String, store: ProfileStore = .shared, configDirectory: String = AppHomePath) {
        self.uuid = uuid
        self.store = store
        jsonFile = "\(configDirectory)/.config.\(uuid).json"
    }

    func run() async throws -> Int {
        guard let fetched = store.fetchOne(uuid: uuid) else {
            throw NSError(domain: "ProfileLatencyTestError", code: 404, userInfo: [NSLocalizedDescriptionKey: "Item not found"])
        }
        // 测试前自动获取证书指纹（allowInsecure 已被新 Xray-core 移除）；失败则由 AdaptCore 回退 Sing-Box。
        item = await CertPinningCoordinator.ensurePinnedCert(for: fetched)
        item.speed = -1
        defer { store.updateSpeed(uuid: uuid, speed: item.speed) }
        bindPort = getRandomPort()
        repeat {
            latencyPort = getRandomPort()
        } while latencyPort == bindPort
        coreType = item.AdaptCore()

        try createV2rayJsonFileForPing()
        defer { try? FileManager.default.removeItem(atPath: jsonFile) }
        let process = try Self.startCore(executable: getCoreFile(mode: coreType), config: jsonFile)
        defer { Self.stopCore(process) }
        try await waitForCore()
        try await ping()
        return item.speed
    }

    private func ping() async throws {
        do {
            let pingTime = try await LatencyTester.test(socksPort: latencyPort)
            item.speed = pingTime

            if let serverIp = await fetchServerIp(port: bindPort), !serverIp.isEmpty {
                item.serverIp = serverIp
                store.updateServerIp(uuid: self.item.uuid, serverIp: serverIp)

                if let serverRegion = await fetchServerLocation(ip: serverIp), !serverRegion.isEmpty {
                    item.serverRegion = serverRegion
                    store.updateServerRegion(uuid: self.item.uuid, serverRegion: serverRegion)
                    logger.info("Server IP location: \(self.item.remark), \(serverIp) -> \(serverRegion)")
                }
            }

            logger.info("Ping success: \(self.item.remark), \(self.item.uuid) \(pingTime)ms")
        } catch {
            logger.info("Ping error: \(self.item.remark), \(self.item.uuid) \(error)")
            throw error
        }
    }

    private func fetchServerIp(port: UInt16) async -> String? {
        return await withCheckedContinuation { continuation in
            let currentConnectionTestURL = UserDefaults.get(forKey: .currentConnectionTestURL, defaultValue: defaultCurrentConnectionTestURL)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let url = URL(string: currentConnectionTestURL.isEmpty ? "https://api.ipify.org?format=json" : currentConnectionTestURL)
                ?? URL(string: "https://api.ipify.org?format=json")!
            let configuration = getProxyUrlSessionConfigure(httpProxyPort: port)
            let session = URLSession(configuration: configuration)

            final class ResumableHolder: @unchecked Sendable {
                var done = false
                var lock = os_unfair_lock()
            }
            let holder = ResumableHolder()

            let finish: @Sendable (String?) -> Void = { result in
                os_unfair_lock_lock(&holder.lock)
                let already = holder.done
                if !already { holder.done = true }
                os_unfair_lock_unlock(&holder.lock)
                guard !already else { return }
                session.invalidateAndCancel()
                continuation.resume(returning: result)
            }

            let task = session.dataTask(with: url) { data, _, error in
                guard error == nil, let data = data,
                      let ip = self.parseIPFromConnectionInfo(data: data) else {
                    finish(nil)
                    return
                }
                finish(ip)
            }
            task.resume()

            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                finish(nil)
            }
        }
    }

    private nonisolated func parseIPFromConnectionInfo(data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["ip", "origin", "query"] {
                if let value = json[key] as? String,
                   let ip = extractFirstIP(from: value) {
                    return ip
                }
            }
        }

        guard let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return extractFirstIP(from: text)
    }

    private nonisolated func extractFirstIP(from text: String) -> String? {
        let pattern = #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else {
            return nil
        }
        return String(text[range])
    }

    private func fetchServerLocation(ip: String) async -> String? {
        if let cached = serverIpCache[ip] {
            return cached
        }

        guard let url = URL(string: "http://ip-api.com/json/\(ip)?fields=countryCode") else {
            return nil
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }

            if let status = json["status"] as? String, status == "fail" {
                return nil
            }

            if let countryCode = json["countryCode"] as? String, !countryCode.isEmpty {
                serverIpCache[ip] = countryCode
                return countryCode
            }

            return nil
        } catch {
            logger.error("fetchServerLocation error: \(error)")
            return nil
        }
    }

    private func createV2rayJsonFileForPing() throws {
        let vCfg = CoreConfigHandler()
        let jsonText = vCfg.toJSON(item: item, httpPort: String(bindPort), latencyPort: String(latencyPort))
        try jsonText.write(to: URL(fileURLWithPath: jsonFile), atomically: true, encoding: .utf8)
    }

    static func startCore(executable: String, config: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = URL(fileURLWithPath: config).deletingLastPathComponent()
        process.arguments = ["run", "-c", config]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    static func stopCore(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func waitForCore() async throws {
        let ready = await waitForPortReady(bindPort, timeout: 2)
        if !ready {
            throw NSError(domain: "ProfileLatencyTestError", code: -1, userInfo: [NSLocalizedDescriptionKey: "Port \(bindPort) not ready after timeout"])
        }
        let latencyReady = await waitForPortReady(latencyPort, timeout: 2)
        if !latencyReady {
            throw NSError(domain: "ProfileLatencyTestError", code: -1, userInfo: [NSLocalizedDescriptionKey: "Latency port \(latencyPort) not ready after timeout"])
        }
    }

    private func waitForPortReady(_ port: UInt16, timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isPortOpen(port) { return true }
            try? await Task.sleep(nanoseconds: 200000000)
        }
        return false
    }
}

/// 正在使用的 WireGuard 节点不能另开核心实例测速: 同一私钥的两个设备连同一对端会互相抢会话, 正在用的连接会断
enum InUseWireGuard {
    static func check(_ item: ProfileEntity) async -> Bool {
        guard item.protocol == .wireguard else { return false }
        let (turnOn, runningProfile, runningCombination) = await MainActor.run {
            (AppState.shared.v2rayTurnOn, AppState.shared.runningProfile, AppState.shared.runningCombination)
        }
        guard turnOn else { return false }
        if !runningCombination.isEmpty {
            let combination = CombinedConfigStore.shared.fetchOne(uuid: runningCombination)
            return combination?.groups.contains { $0.outboundProfileUUIDs.contains(item.uuid) } ?? false
        }
        return runningProfile == item.uuid
    }

    /// 单节点模式经当前核心的 latency-in 测(强制走代理, 不另开实例); 组合模式的节点延迟由组合延迟统计更新, 这里保留原值
    static func pingThroughRunningCore(_ item: ProfileEntity) async -> Int {
        let runningCombination = await MainActor.run { AppState.shared.runningCombination }
        guard runningCombination.isEmpty, let port = LatencyTester.runningInboundPort() else {
            logger.info("skip ping for in-use wireguard \(item.remark): keep \(item.speed)ms")
            return item.speed
        }
        let speed = (try? await LatencyTester.test(socksPort: port)) ?? -1
        _ = ProfileStore.shared.updateSpeed(uuid: item.uuid, speed: speed)
        return speed
    }
}

actor RunningProfileCheck {
    static let shared = RunningProfileCheck()

    private let maxRetries = 3
    private let maxFailures = 3

    private var failureCount = 0
    private var isExecuting = false
    private var item: ProfileEntity = ProfileEntity()

    private func localized(_ label: LanguageLabel, _ arguments: CVarArg...) async -> String {
        let format = await MainActor.run { LanguageManager.shared.localizedString(label.rawValue) }
        if arguments.isEmpty { return format }
        return String(format: format, arguments: arguments)
    }

    /// 开始 Ping 流程
    func check() async throws {
        guard !isExecuting else {
            logger.info("Ping task is already running.")
            return
        }
        guard let item = ProfileStore.shared.getRunning() else {
            let title = await localized(.StartFailed)
            let message = await localized(.DiagConfigFileMissing)
            noticeTip(title: title, informativeText: message)
            return
        }
        self.item = item
        NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingStartSingleNodeFormat, item.remark))
        // 睡眠
        try await Task.sleep(nanoseconds: 2 * 1000000000) // Wait for 2 seconds
        // 替换
        // 控制
        isExecuting = true
        defer { isExecuting = false }

        guard let port = LatencyTester.runningInboundPort() else {
            logger.info("RunningProfileCheck: no \(latencyInboundTag) inbound in config, skip")
            return
        }
        var retries = 0
        var success = false
        while retries < maxRetries && !success {
            do {
                let pingTime = try await LatencyTester.test(socksPort: port)
                logger.info("Ping success, time: \(pingTime)ms")
                NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingSuccessFormat, item.remark, pingTime))
                resetFailureCount()
                success = true
            } catch {
                retries += 1
                NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingFailureRetryFormat, item.remark, retries, error.localizedDescription))
                logger.info("Ping failed (\(retries)/\(self.maxRetries)): \(error)")
            }
        }

        if !success {
            await handleFailure()
        } else {
            NotificationCenter.default.post(name: NOTIFY_UPDATE_LATENCY_TEST, object: await localized(.PingCompleteSingleNodeFormat, item.remark))
        }
    }

    private func updateSpeed(pingTime: Int) {
        // 更新 speed
        Task {
            await AppState.shared.setLatency(latency: Double(pingTime))
        }
        ProfileStore.shared.updateSpeed(uuid: item.uuid, speed: pingTime)
    }

    /// 重置失败计数
    private func resetFailureCount() {
        failureCount = 0
    }

    /// 处理失败逻辑
    private func handleFailure() async {
        // 更新 ping 结果
        updateSpeed(pingTime: -1)
        failureCount += 1
        if failureCount >= maxFailures {
            failureCount = 0
            logger.info("Ping failed \(self.maxFailures) times, switching to backup...")
            await switchServer()
        }
    }

    /// 切换到备用服务器
    private func switchServer() async {
        // 实现切换逻辑，比如更新 AppState.shared.pingURL 或其他参数
        await chooseNewServer(uuid: item.uuid)
    }

    func chooseNewServer(uuid: String) async {
        guard UserDefaults.getBool(forKey: .autoSelectFastestServer) else {
            logger.info(" - choose new server: disabled")
            return
        }

        guard let newSvrName = ProfileStore.shared.getFastOne(excluding: uuid)?.uuid else { return }

        logger.info(" - choose new server: \(newSvrName)")
        UserDefaults.set(forKey: .runningProfile, value: newSvrName)
        Task {
            await V2rayLaunch.shared.restart()
            await AppMenuManager.shared.refreshServerItems()
        }
    }
}
