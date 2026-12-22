//
//  AppMenu.swift
//  V2rayU
//
//  Created by yanue on 2025/8/5.
//

import AppKit
import SwiftUI
import Combine
import KeyboardShortcuts

@MainActor
final class AppMenuManager: NSObject, NSMenuDelegate {
    static let shared = AppMenuManager()

    let versionController = AppVersionController()

    private var inited = false
    private var statusItem: NSStatusItem!
    private let statusItemView = StatusItemView()
    private let coreStatusView = CoreStatusItemView()
    // menu items
    private var coreStatusItem: NSMenuItem!
    private var toggleCoreItem: NSMenuItem!
    private var viewCoreConfigItem: NSMenuItem!
    private var viewTunConfigItem: NSMenuItem!
    private var viewPacItem: NSMenuItem!
    private var viewCoreLogItem: NSMenuItem!
    private var viewTunLogItem: NSMenuItem!
    private var clearLogFilesItem: NSMenuItem!
    private var viewFilesItem: NSMenuItem!
    private var openHomeFolderItem: NSMenuItem!
    private var viewFilesSubMenu: NSMenu!
    private var pacModeItem: NSMenuItem!
    private var tunModeItem: NSMenuItem!
    private var globalModeItem: NSMenuItem!
    private var manualModeItem: NSMenuItem!
    private var routingItem: NSMenuItem!
    private var routingSubMenu: NSMenu!
    private var goRoutingSettingItem: NSMenuItem!
    /// 路由子菜单里快捷分流段的起点(分隔线), 打开时从它后面重建
    private var quickRoutingAnchor: NSMenuItem?
    private var goCombinationSettingItem: NSMenuItem!
    private var serverItem: NSMenuItem!
    private var serverSubMenu: NSMenu!
    private var goServerSettingItem: NSMenuItem!
    private var goSubscriptionsItem: NSMenuItem!
    private var pacSettingsItem: NSMenuItem!
    private var pingItem: NSMenuItem!
    private var diagnosticsItem: NSMenuItem!
    private var importServersItem: NSMenuItem!
    private var scanQRCodeItem: NSMenuItem!
    private var shareQRCodeItem: NSMenuItem!
    private var copyHttpProxyItem: NSMenuItem!
    private var goPreferencesItem: NSMenuItem!
    private var openMainWindowItem: NSMenuItem!
    private var importShareItem: NSMenuItem!
    private var checkForUpdatesItem: NSMenuItem!
    private var helpItem: NSMenuItem!
    private var quitItem: NSMenuItem!
    private var pingTip: String = ""
    private let pingTipSubject = PassthroughSubject<String, Never>()
    private var cancellables = Set<AnyCancellable>()
    private weak var statusMenu: NSMenu?

    // 缓存：避免在 updateMenuTitles / coreTitle 等热路径中重复执行同步 DB 查询
    private var cachedServerCount: Int = 0
    private var cachedCombos: [CombinedConfigEntity] = []

    override private init() {
        super.init()
        // 监听窗口失去焦点时重置状态栏高亮（修复多显示器下高亮状态卡住问题 #1636）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resetHighlight),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )

        pingTipSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tip in
                self?.pingItem?.title = String(localized: .LatencyTest) + " \(tip)"
            }
            .store(in: &cancellables)

        // 监听 isCoreStarting 变化，同步禁用/启用 toggleCore 和模式切换菜单项
        AppState.shared.$isCoreStarting
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isCoreStarting in
                uiLogger.info("Combine.$isCoreStarting sink: isCoreStarting=\(isCoreStarting)")
                self?.refreshBasicMenus()
            }
            .store(in: &cancellables)

        // 状态栏与菜单顶部状态行：objectWillChange 在赋值前发出，切到下一轮主队列再读取新值
        AppState.shared.objectWillChange
            .merge(with: AppSettings.shared.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatusViews()
            }
            .store(in: &cancellables)

        // 监听键盘快捷键变化
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardShortcutsDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )

        // 监听语言切换
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languageDidChange),
            name: .languageDidChange,
            object: nil
        )
    }

    @objc private nonisolated func languageDidChange() {
        Task { @MainActor in
            AppMenuManager.shared.refreshAllMenus()
        }
    }

    @objc private nonisolated func keyboardShortcutsDidChange() {
        Task { @MainActor in
            AppMenuManager.shared.updateMenuKeyEquivalents()
        }
    }

    func setupStatusItem() {
        setStatusItem()
        setupMenu()
    }

    func setStatusItem() {
        // 宽度由 refreshStatusViews 按 StatusItemView 内容显式设置，避免 variableLength 推算宽度留出空隙
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.addSubview(statusItemView)
            statusItemView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                statusItemView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                statusItemView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                statusItemView.topAnchor.constraint(equalTo: button.topAnchor),
                statusItemView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            ])
        }
        refreshStatusViews()
    }

    func refreshStatusViews() {
        let width = statusItemView.update(appState: AppState.shared, settings: AppSettings.shared)
        if let statusItem, statusItem.length != width {
            statusItem.length = width
        }
        coreStatusView.update(appState: AppState.shared)
    }

    func refreshPingTip(pingTip: String) {
        pingTipSubject.send(pingTip)
    }

    func refreshServerItems() {
        // 通知服务器窗口列表同步刷新(菜单未初始化时也要发)
        NotificationCenter.default.post(name: NOTIFY_PROFILES_CHANGED, object: nil)
        guard inited else { return }
        serverSubMenu = getServerSubMenus()
        serverItem.submenu = serverSubMenu
        // getServerSubMenus() 内部已获取完整数据，此处缓存 count 供 updateMenuTitles 使用
        cachedServerCount = ProfileStore.shared.fetchAll().count
        let title = cachedServerCount > 0 ? "\(String(localized: .ServerList)) (\(cachedServerCount))" : String(localized: .ServerList)
        serverItem.title = title
    }

    func refreshRoutingItems() {
        guard inited else { return }
        routingSubMenu = getRoutingSubMenus()
        routingItem.submenu = routingSubMenu
    }

    func refreshCombinedConfigItems() {
        refreshServerItems()
    }

    func refreshBasicMenus() {
        let isStarting = AppState.shared.isCoreStarting
        // 刷新模式状态
        toggleCoreItem?.title = coreTitle()
        toggleCoreItem?.isEnabled = !isStarting
        diagnosticsItem?.isHidden = !(AppState.shared.v2rayTurnOn || AppState.shared.lastStartFailed)
        pacModeItem.state = (.pac == AppState.shared.runMode) ? .on : .off
        pacModeItem.isEnabled = !isStarting
        tunModeItem.state = (.tun == AppState.shared.runMode) ? .on : .off
        tunModeItem.isEnabled = !isStarting
        globalModeItem.state = (.global == AppState.shared.runMode) ? .on : .off
        globalModeItem.isEnabled = !isStarting
        manualModeItem.state = (.manual == AppState.shared.runMode) ? .on : .off
        manualModeItem.isEnabled = !isStarting

        // 禁用/启用路由和服务器子菜单
        routingItem?.isEnabled = !isStarting
        serverItem?.isEnabled = !isStarting

        // 刷新快捷键显示
        updateMenuKeyEquivalents()
    }

    func refreshAllMenus() {
        refreshBasicMenus()
        refreshServerItems()
        refreshRoutingItems()
        updateMenuTitles()
    }

    /// 从数据库加载服务器和路由菜单。
    /// 必须在 AppInstaller.checkInstall() 之后调用，确保数据库目录已创建且权限正确。
    func loadDatabaseMenus() {
        refreshServerItems()
        refreshRoutingItems()
        // 刷新后 cachedServerCount 已更新，直接使用缓存值
        if cachedServerCount > 0 {
            serverItem.title = "\(String(localized: .ServerList)) (\(cachedServerCount))"
        }
    }

    private func coreTitle() -> String {
        if AppState.shared.isCoreStarting {
            return String(localized: "Starting...")
        }
        let onOff = AppState.shared.v2rayTurnOn ? String(localized: .TurnCoreOff) : String(localized: .TurnCoreOn)
        guard AppState.shared.v2rayTurnOn else { return onOff }
        if AppState.shared.runMode == .tun && AppState.shared.tunRecovering {
            return "\(onOff) · \(String(localized: .TunRecovering))"
        }

        let coreName: String
        if !AppState.shared.runningCombination.isEmpty,
           let combo = cachedCombos.first(where: { $0.uuid == AppState.shared.runningCombination }) {
            if let forced = combo.coreType?.forcedCoreType {
                coreName = forced.displayName
            } else {
                // auto: 走 resolveCombination 逻辑确定实际 core
                if let resolved = CoreConfigHandler().resolveCombination(combo) {
                    coreName = resolved.coreType.displayName
                } else {
                    return onOff
                }
            }
        } else if let server = AppState.shared.runningServer {
            coreName = server.AdaptCore().displayName
        } else {
            return onOff
        }
        return "\(onOff) (\(coreName))"
    }

    private func updateMenuKeyEquivalents() {
        // toggleCoreItem
        setKeyEquivalent(for: .toggleV2rayOnOff, menuItem: toggleCoreItem)
        // Tun Mode
        setKeyEquivalent(for: .switchToTunnelMode, menuItem: tunModeItem)
        // Global Mode
        setKeyEquivalent(for: .switchToGlobalMode, menuItem: globalModeItem)
        // Manual Mode
        setKeyEquivalent(for: .switchToManualMode, menuItem: manualModeItem)
        // PAC Mode
        setKeyEquivalent(for: .switchToPacMode, menuItem: pacModeItem)
        // View shortcuts
        setKeyEquivalent(for: .viewConfigJson, menuItem: viewCoreConfigItem)
        setKeyEquivalent(for: .viewPacFile, menuItem: viewPacItem)
        setKeyEquivalent(for: .viewLog, menuItem: viewCoreLogItem)
        // Tools shortcuts
        setKeyEquivalent(for: .pingSpeed, menuItem: pingItem)
        setKeyEquivalent(for: .importServers, menuItem: importServersItem)
        setKeyEquivalent(for: .scanQRCode, menuItem: scanQRCodeItem)
        setKeyEquivalent(for: .shareQRCode, menuItem: shareQRCodeItem)
        setKeyEquivalent(for: .copyHttpProxy, menuItem: copyHttpProxyItem)
    }

    private func setKeyEquivalent(for name: KeyboardShortcuts.Name, menuItem: NSMenuItem?) {
        guard let menuItem = menuItem else { return }

        if let shortcut = KeyboardShortcuts.getShortcut(for: name), let key = shortcut.key {
            menuItem.keyEquivalent = keyToString(key)
            menuItem.keyEquivalentModifierMask = shortcut.modifiers
        } else {
            menuItem.keyEquivalent = ""
            menuItem.keyEquivalentModifierMask = []
        }
    }

    private func keyToString(_ key: KeyboardShortcuts.Key) -> String {
        let keyCode = key.rawValue

        // Map common keys to their string representations
        let keyMap: [Int: String] = [
            0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H",
            0x05: "G", 0x06: "Z", 0x07: "X", 0x08: "C", 0x09: "V",
            0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R",
            0x10: "Y", 0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3",
            0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=", 0x19: "9",
            0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]",
            0x1F: "O", 0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P",
            0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";",
            0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M",
            0x2F: ".", 0x32: "`", 0x24: "\r", 0x30: "\t", 0x31: " ",
            0x33: "\u{8}", 0x35: "\u{1B}",  // Delete and Escape
            0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4",
            0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8",
            0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        ]

        return keyMap[keyCode] ?? String(format: "0x%02X", keyCode)
    }

    func updateMenuTitles() {
        if !inited {
            return
        }
        // coreStatusItem 由 refreshStatusViews() 跟随 AppState 刷新，无需手动更新 title
        pingItem?.title = String(localized: .LatencyTest) + " \(self.pingTip)"
        diagnosticsItem?.title = String(localized: .Diagnostics)
        toggleCoreItem?.title = coreTitle()
        viewCoreConfigItem?.title = String(localized: .ViewConfigJson)
        viewPacItem?.title = String(localized: .ViewPacFile)
        viewCoreLogItem?.title = String(localized: .ViewCoreLog)
        viewTunLogItem?.title = String(localized: .ViewTunLog)
        clearLogFilesItem?.title = String(localized: .ClearAllLogs)
        viewFilesItem?.title = String(localized: .ViewFiles)
        pacModeItem?.title = String(localized: .PacMode)
        globalModeItem?.title = String(localized: .GlobalMode)
        manualModeItem?.title = String(localized: .ManualMode)
        tunModeItem?.title = String(localized: .TunMode)
        goSubscriptionsItem?.title = String(localized: .GoSubscriptionSettings)
        goRoutingSettingItem?.title = String(localized: .GoRoutingSettings)
        goServerSettingItem?.title = String(localized: .GoServerSettings)
        goCombinationSettingItem?.title = String(localized: .GoCombinationSettings)
        goPreferencesItem?.title = String(localized: .GoPreferences)
        openMainWindowItem?.title = String(localized: .OpenMainWindow)
        importShareItem?.title = String(localized: .ImportAndShare)
        pacSettingsItem?.title = String(localized: .PAC)
        importServersItem?.title = String(localized: .ImportServersFromClipboard)
        scanQRCodeItem?.title = String(localized: .ScanQRCodeFromScreen)
        shareQRCodeItem?.title = String(localized: .ShareQrCode)
        copyHttpProxyItem?.title = String(localized: .CopyHttpProxyShellExportLine)
        checkForUpdatesItem?.title = String(localized: .CheckForUpdates)+" (V2rayU v\(appVersion))"
        let xrayVer = getCoreShortVersion()
        let singBoxVer = getSingboxShortVersion()
        helpItem?.title = String(localized: .Help)+" (Xray \(xrayVer) | Singbox \(singBoxVer))"
        quitItem?.title = String(localized: .Quit)
        routingItem?.title = String(localized: .RoutingList)
        serverItem?.title = cachedServerCount > 0 ? "\(String(localized: .ServerList)) (\(cachedServerCount))" : String(localized: .ServerList)
    }


    private func setupMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // 基本菜单项
        coreStatusItem = getCoreStatusItem()
        menu.addItem(coreStatusItem)
        diagnosticsItem = NSMenuItem(title: String(localized: .Diagnostics), action: #selector(openDiagnostics), keyEquivalent: "")

        toggleCoreItem = NSMenuItem(title: AppState.shared.v2rayTurnOn ? String(localized: .TurnCoreOff) : String(localized: .TurnCoreOn), action: #selector(toggleRunning), keyEquivalent: "t")
        viewCoreConfigItem = NSMenuItem(title: String(localized: .ViewConfigJson), action: #selector(viewCoreConfig), keyEquivalent: "")
        viewTunConfigItem = NSMenuItem(title: String(localized: .ViewTunJson), action: #selector(viewTunConfig), keyEquivalent: "")
        viewPacItem = NSMenuItem(title: String(localized: .ViewPacFile), action: #selector(viewPacFile), keyEquivalent: "")
        viewCoreLogItem = NSMenuItem(title: String(localized: .ViewCoreLog), action: #selector(openCoreLogs), keyEquivalent: "")
        viewTunLogItem = NSMenuItem(title: String(localized: .ViewTunLog), action: #selector(openTunLogs), keyEquivalent: "")
        clearLogFilesItem = NSMenuItem(title: String(localized: .ClearAllLogs), action: #selector(clearLogs), keyEquivalent: "")
        openHomeFolderItem = NSMenuItem(title: String(localized: .OpenHomeFolder), action: #selector(openHomeFolder), keyEquivalent: "")
        viewFilesItem = getViewFilesMenu()
        menu.addItem(toggleCoreItem)
        // 诊断紧跟启停: 核心开着显示; 关着但上次启动失败也显示(正是需要诊断的时候); 用户主动关掉才隐藏
        diagnosticsItem.isHidden = !(AppState.shared.v2rayTurnOn || AppState.shared.lastStartFailed)
        menu.addItem(diagnosticsItem)
        menu.addItem(NSMenuItem.separator())
        openMainWindowItem = NSMenuItem(title: String(localized: .OpenMainWindow), action: #selector(openMainWindowFromMenu), keyEquivalent: "o")
        menu.addItem(openMainWindowItem)
        menu.addItem(viewFilesItem)
        menu.addItem(NSMenuItem.separator())
        // 模式切换
        pacModeItem = getRunModeItem(mode: .pac, title: String(localized: .PacMode))
        globalModeItem = getRunModeItem(mode: .global, title: String(localized: .GlobalMode))
        manualModeItem = getRunModeItem(mode: .manual, title: String(localized: .ManualMode))
        tunModeItem = getRunModeItem(mode: .tun, title: String(localized: .TunMode))
        menu.addItem(tunModeItem)
        menu.addItem(globalModeItem)
        menu.addItem(pacModeItem)
        menu.addItem(manualModeItem)
        menu.addItem(NSMenuItem.separator())
        // 路由与服务器 — use placeholder items to avoid triggering
        // AppDatabase.shared before AppInstaller.checkInstall() has run.
        routingItem = NSMenuItem(title: String(localized: .RoutingList), action: nil, keyEquivalent: "")
        routingItem.submenu = NSMenu()
        serverItem = NSMenuItem(title: String(localized: .ServerList), action: nil, keyEquivalent: "")
        serverItem.submenu = NSMenu()
        // 预先初始化一次
        pingItem = NSMenuItem(title: String(localized: .LatencyTest) + "\(self.pingTip)", action: #selector(pingSpeed), keyEquivalent: "")
        menu.addItem(serverItem)
        menu.addItem(routingItem)
        menu.addItem(pingItem)
        // 预先初始化一次
        goRoutingSettingItem = NSMenuItem(title: String(localized: .GoRoutingSettings), action: #selector(openRoutingTab), keyEquivalent: "")
        goSubscriptionsItem = NSMenuItem(title: String(localized: .GoSubscriptionSettings), action: #selector(openPreferenceSubscribe), keyEquivalent: "")
        goServerSettingItem = NSMenuItem(title: String(localized: .GoServerSettings), action: #selector(openServerTab), keyEquivalent: "")
        goCombinationSettingItem = NSMenuItem(title: String(localized: .GoCombinationSettings), action: #selector(openCombinationTab), keyEquivalent: "")
        goPreferencesItem = NSMenuItem(title: String(localized: .GoPreferences), action: #selector(openPreferenceGeneral), keyEquivalent: ",")
        // 订阅 / 服务器 / 组合 / 路由四个入口都是主窗口里的页, 合成一个"打开主窗口"(放在诊断下面)

        // 导入与分享: 不常用, 收进子菜单
        importServersItem = NSMenuItem(title: String(localized: .ImportServersFromClipboard), action: #selector(ImportFromPasteboard), keyEquivalent: "")
        scanQRCodeItem = NSMenuItem(title: String(localized: .ScanQRCodeFromScreen), action: #selector(scanQrcode), keyEquivalent: "")
        shareQRCodeItem = NSMenuItem(title: String(localized: .ShareQrCode), action: #selector(generateQrcode), keyEquivalent: "")
        copyHttpProxyItem = NSMenuItem(title: String(localized: .CopyHttpProxyShellExportLine), action: #selector(copyExportCommand), keyEquivalent: "")
        let importShareMenu = NSMenu()
        for item in [importServersItem!, scanQRCodeItem!, shareQRCodeItem!, copyHttpProxyItem!] {
            item.target = self
            importShareMenu.addItem(item)
        }
        importShareItem = NSMenuItem(title: String(localized: .ImportAndShare), action: nil, keyEquivalent: "")
        importShareItem.submenu = importShareMenu
        // 放在服务器操作那一组后面
        menu.insertItem(importShareItem, at: menu.index(of: pingItem) + 1)

        // 设置与帮助
        checkForUpdatesItem = NSMenuItem(title: String(localized: .CheckForUpdates)+" (V2rayU v\(appVersion))", action: #selector(checkForUpdate), keyEquivalent: "")
        helpItem = NSMenuItem(title: String(localized: .Help), action: #selector(goHelp), keyEquivalent: "")
        // 异步填充版本号，避免在 setupMenu 中同步调用 shell() 阻塞主线程
        DispatchQueue.global(qos: .utility).async {
            let xrayVer = getCoreShortVersion()
            let singboxVer = getSingboxShortVersion()
            DispatchQueue.main.async { [weak self] in
                self?.helpItem?.title = String(localized: .Help) + " (Xray \(xrayVer) | Singbox \(singboxVer))"
            }
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(checkForUpdatesItem)
        menu.addItem(helpItem)
        menu.addItem(NSMenuItem.separator())

        quitItem = NSMenuItem(title: String(localized: .Quit), action: #selector(terminateApp), keyEquivalent: "q")
        menu.addItem(quitItem)

        // 为所有菜单项设置 target
        for item in menu.items {
            item.target = self
        }

        menu.delegate = self
        statusItem.menu = menu
        statusMenu = menu
        self.inited = true
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        if menu === statusMenu {
            statusItem.button?.isHighlighted = false
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === routingSubMenu else { return }
        populateQuickRoutingMenu()
    }

    // MARK: - 快捷分流

    private func populateQuickRoutingMenu() {
        guard let menu = routingSubMenu, let anchor = quickRoutingAnchor, menu.items.contains(anchor) else { return }
        // 只重建分隔线后面的部分, 路由列表不动
        while menu.items.last !== anchor, let last = menu.items.last { menu.removeItem(last) }
        let header = disabledItem(String(localized: .QuickRouting))
        menu.addItem(header)

        guard AppState.shared.v2rayTurnOn else {
            menu.addItem(disabledItem(String(localized: .CoreNotRunning)))
            return
        }
        let loading = disabledItem(String(localized: .Loading))
        menu.addItem(loading)
        Task { @MainActor in
            guard await V2rayLaunch.shared.lastCore == .SingBox else {
                // 菜单可能已被再次打开重建过, loading 不在了就别动
                guard menu.items.contains(loading) else { return }
                menu.removeItem(loading)
                menu.addItem(disabledItem(String(localized: .ConnectionsSingboxOnly)))
                return
            }
            let hosts = (try? await ClashConnectionsHandler.shared.fetch().list)
                .map { Self.recentHosts($0) } ?? []
            guard menu.items.contains(loading) else { return }
            menu.removeItem(loading)
            if hosts.isEmpty {
                menu.addItem(disabledItem(String(localized: .QuickRoutingNoConnections)))
                return
            }
            for host in hosts {
                let item = NSMenuItem(title: host, action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for target in QuickRuleTarget.allCases {
                    let t = NSMenuItem(title: String(localized: target.label), action: #selector(addQuickRule), keyEquivalent: "")
                    t.target = self
                    t.representedObject = [host, target.rawValue]
                    sub.addItem(t)
                }
                item.submenu = sub
                menu.addItem(item)
            }
        }
    }

    /// 最近连接的域名, 新的在前, 去重, 最多 15 个; 只收域名不收 IP
    static func recentHosts(_ connections: [ClashConnection], limit: Int = 15) -> [String] {
        var seen = Set<String>()
        var hosts: [String] = []
        let sorted = connections.sorted { $0.start > $1.start }
        for c in sorted {
            guard !c.metadata.host.isEmpty, let host = QuickRouting.normalizeHost(c.metadata.host),
                  !isIp(str: host), !isIPv6Literal(host), seen.insert(host).inserted else { continue }
            hosts.append(host)
            if hosts.count >= limit { break }
        }
        return hosts
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func addQuickRule(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let target = QuickRuleTarget(rawValue: pair[1]) else { return }
        QuickRouting.add(host: pair[0], target: target)
    }

    @objc private func openMainWindowFromMenu(_ sender: Any?) {
        NavigationState.shared.mainTab = .status
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openConnectionsTab(_ sender: Any?) {
        NavigationState.shared.mainTab = .connections
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func resetHighlight() {
        statusItem.button?.isHighlighted = false
    }

    func getCoreStatusItem() -> NSMenuItem {
        let item = NSMenuItem()
        coreStatusView.update(appState: AppState.shared)
        let size = coreStatusView.fittingSize
        coreStatusView.frame = NSRect(x: 0, y: 0, width: max(size.width, 280), height: size.height)
        item.view = coreStatusView
        item.isEnabled = false
        return item
    }

    func getViewFilesMenu() -> NSMenuItem {
        viewCoreLogItem.target = self
        viewTunLogItem.target = self
        clearLogFilesItem.target = self
        viewCoreConfigItem.target = self
        viewTunConfigItem.target = self
        viewPacItem.target = self
        openHomeFolderItem.target = self

        viewFilesSubMenu = NSMenu()
        viewFilesSubMenu.addItem(openHomeFolderItem)
        viewFilesSubMenu.addItem(NSMenuItem.separator())
        viewFilesSubMenu.addItem(viewCoreConfigItem)
        viewFilesSubMenu.addItem(viewTunConfigItem)
        viewFilesSubMenu.addItem(viewPacItem)
        viewFilesSubMenu.addItem(NSMenuItem.separator())
        viewFilesSubMenu.addItem(viewCoreLogItem)
        viewFilesSubMenu.addItem(viewTunLogItem)
        viewFilesSubMenu.addItem(NSMenuItem.separator())
        viewFilesSubMenu.addItem(clearLogFilesItem)

        let item = NSMenuItem(title: String(localized: .ViewFiles), action: nil, keyEquivalent: "")
        item.submenu = viewFilesSubMenu
        return item
    }

    func getRoutingItem() -> NSMenuItem {
        routingSubMenu = getRoutingSubMenus()
        let item = NSMenuItem(title: String(localized: .RoutingList), action: nil, keyEquivalent: "")
        item.submenu = routingSubMenu
        return item
    }

    func getRunModeItem(mode: RunMode, title: String) -> NSMenuItem {
        let menu = NSMenuItem()
        menu.title = title
        menu.action = #selector(switchRunMode)
        menu.representedObject = mode.rawValue
        menu.isEnabled =  true
        menu.target = self
        menu.state = (AppState.shared.v2rayTurnOn && mode == AppState.shared.runMode) ? .on : .off
        menu.toolTip = String(localized: mode.tip)
        return menu
    }

    /// 路由子菜单: 上半是路由列表(切换用哪套), 分隔线下是快捷分流(最近域名一键加进当前路由), 打开时再填
    func getRoutingSubMenus() -> NSMenu {
        let menu = NSMenu()
        let routings = RoutingStore.shared.fetchAll()
        for routing in routings {
            let item = createRoutingMenuItem(routing: routing)
            menu.addItem(item)
        }
        let anchor = NSMenuItem.separator()
        menu.addItem(anchor)
        quickRoutingAnchor = anchor
        let header = disabledItem(String(localized: .QuickRouting))
        menu.addItem(header)
        menu.delegate = self
        return menu
    }

    private func createRoutingMenuItem(routing: RoutingEntity) -> NSMenuItem {
        let item = NSMenuItem(title: routing.remark, action: #selector(switchRouting), keyEquivalent: "")
        item.representedObject = routing.uuid
        item.isEnabled = !AppState.shared.isCoreStarting
        item.target = self
        item.state = (routing.uuid == AppState.shared.runningRouting) ? .on : .off
        return item
    }

    func getCombinedConfigSubMenus() -> NSMenu {
        let menu = NSMenu()
        let combos = CombinedConfigStore.shared.fetchAll()
        for combo in combos {
            let item = NSMenuItem(title: combo.displayName, action: #selector(switchCombination), keyEquivalent: "")
            item.representedObject = combo.uuid
            item.isEnabled = !AppState.shared.isCoreStarting
            item.target = self
            item.state = (combo.uuid == AppState.shared.runningCombination) ? .on : .off
            let groupCount = combo.groups.count
            let profileCount = combo.groups.reduce(0) { $0 + $1.outboundProfileUUIDs.count }
            item.toolTip = "groups: \(groupCount), profiles: \(profileCount)"
            menu.addItem(item)
        }
        return menu
    }

    func getServerItem() -> NSMenuItem {
        serverSubMenu = getServerSubMenus()
        let title = cachedServerCount > 0 ? "\(String(localized: .ServerList)) (\(cachedServerCount))" : String(localized: .ServerList)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = serverSubMenu
        return item
    }

    func getServerSubMenus() -> NSMenu {

        let menu = NSMenu()

        // 组合配置列表放在顶部
        let combos = CombinedConfigStore.shared.fetchAll()
        cachedCombos = combos  // 缓存供 coreTitle() 使用，避免重复查询
        for combo in combos {
            let isActive = combo.uuid == AppState.shared.runningCombination
            let comboColor = CombinationColor(rawValue: combo.colorName) ?? .blue
            let dotImage = coloredDotImage(color: comboColor.nsColor, size: NSSize(width: 10, height: 10), filled: true)
            let dotAttachment = NSTextAttachment()
            dotAttachment.image = dotImage
            dotAttachment.bounds = CGRect(x: 0, y: -2, width: 10, height: 10)
            let indicatorText = " [\(String(localized: .CombinationIndicator))]"
            let displayText = " \(combo.displayName)"
            let attrStr = NSMutableAttributedString(attachment: dotAttachment)
            attrStr.append(NSAttributedString(string: indicatorText, attributes: [.foregroundColor: comboColor.nsColor]))
            attrStr.append(NSAttributedString(string: displayText))
            let item = NSMenuItem(title: "", action: #selector(switchCombination), keyEquivalent: "")
            item.attributedTitle = attrStr
            item.representedObject = combo.uuid
            item.isEnabled = !AppState.shared.isCoreStarting
            item.target = self
            item.state = isActive ? .on : .off
            let groupCount = combo.groups.count
            let profileCount = combo.groups.reduce(0) { $0 + $1.outboundProfileUUIDs.count }
            item.toolTip = "groups: \(groupCount), profiles: \(profileCount)"
            menu.addItem(item)
        }

        if !combos.isEmpty {
            menu.addItem(NSMenuItem.separator())
        }

        // 直接拿有序数组
        let groupedServers = ProfileStore.shared.getGroupedProfiles()
        let useGrouping = groupedServers.count >= 2

        if useGrouping {
            for (name, profiles) in groupedServers {
                let count = profiles.count
                let groupName = (name.isEmpty ? "Default" : name) + " (\(count))"
                let subMenu = NSMenu()
                let groupItem = NSMenuItem()
                groupItem.title = groupName
                groupItem.submenu = subMenu
                groupItem.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                groupItem.state = AppState.shared.runningCombination.isEmpty && profiles.contains { $0.uuid == AppState.shared.runningProfile } ? .on : .off

                for profile in profiles {
                    let item = createServerMenuItem(profile: profile)
                    subMenu.addItem(item)
                }
                menu.addItem(groupItem)
            }
        } else {
            for (_, profiles) in groupedServers {
                for profile in profiles {
                    let item = createServerMenuItem(profile: profile)
                    menu.addItem(item)
                }
            }
        }
        // 一个节点都没有: 给出添加入口, 不然子菜单是空的不知道该干嘛
        if combos.isEmpty && groupedServers.allSatisfy({ $0.1.isEmpty }) {
            let addServer = NSMenuItem(title: String(localized: .AddServer), action: #selector(openServerTab), keyEquivalent: "")
            addServer.target = self
            let addSub = NSMenuItem(title: String(localized: .AddSubscription), action: #selector(openPreferenceSubscribe), keyEquivalent: "")
            addSub.target = self
            menu.addItem(addServer)
            menu.addItem(addSub)
        }
        return menu
    }

    // 辅助方法：创建对齐的服务器菜单项
    private func createServerMenuItem(profile: ProfileEntity) -> NSMenuItem {
        let speedText: String = "[\(profile.speed)ms]"
        let speedColor: NSColor = getSpeedColor(latency: Double(profile.speed))

        var prefix = ""
        if AppSettings.shared.showCountryFlag && !profile.serverRegion.isEmpty {
            prefix = countryCodeToEmoji(profile.serverRegion) + " "
        }

        // Ping值放前面
        let title = "\(speedText) \(prefix)\(profile.remark)"

        let item = NSMenuItem()
        item.attributedTitle = createColoredAttributedTitle(
            title: title,
            speedRange: NSRange(location: 0, length: speedText.count),
            speedColor: speedColor
        )
        item.action = #selector(switchServer)
        item.keyEquivalent = ""
        item.representedObject = profile.uuid
        item.isEnabled = !AppState.shared.isCoreStarting
        item.target = self
        item.state = (AppState.shared.runningCombination.isEmpty && profile.uuid == AppState.shared.runningProfile) ? .on : .off
        item.toolTip = "\(profile.`protocol`)-\(profile.address):\(profile.port)-\(profile.uuid)"

        return item
    }

    private func createColoredAttributedTitle(title: String, speedRange: NSRange, speedColor: NSColor) -> NSAttributedString {
        let attributedString = NSMutableAttributedString(string: title)

        // 设置整体字体
        attributedString.addAttributes([
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor
        ], range: NSRange(location: 0, length: title.count))

        // 为速度文本设置颜色
        attributedString.addAttributes([
            .foregroundColor: speedColor,
            .font: NSFont.boldSystemFont(ofSize: NSFont.labelFontSize)
        ], range: speedRange)

        return attributedString
    }

    func openAdvanceSetting() {
        NavigationState.shared.mainTab = .setting
        NavigationState.shared.settingTab = .general
        MainWindowManager.shared.openMainWindow()
    }

    func openConfigFile() {
        openLocalHttpUrl(getLocalConfigUrl())
    }

    func openTunConfigFile() {
        openLocalHttpUrl(getLocalTunConfigUrl())
    }

    func openPacFile() {
        openLocalHttpUrl(getLocalPacUrl())
    }

    private func openLocalHttpUrl(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        } else {
            noticeTip(title: "Open URL failed", informativeText: "Invalid URL: \(urlString)")
        }
    }

    func openLogsFile() {
        OpenLogs(logFilePath: coreLogFilePath)
    }

    func pingSpeedTest() {
        Task {
            await LatencyTestRunner.shared.runAll()
        }
    }

    func importFromPasteboard() {
        if let uri = NSPasteboard.general.string(forType: .string), uri.count > 0 {
            importUri(url: uri)
        } else {
            noticeTip(title: "import server fail", informativeText: "no found vmess:// or vless:// or trojan:// or anytls:// or naive:// or naive+https:// or tuic:// or wireguard:// or ss:// from Pasteboard")
        }
    }

    func scanQRCode() {
        Task { @MainActor in
            let title = String(localized: .ScanQRCodeFromScreen)
            if !CGPreflightScreenCaptureAccess() {
                let prompt = NSAlert()
                prompt.messageText = title
                prompt.informativeText = String(localized: .ScanCaptureExplanation)
                prompt.addButton(withTitle: String(localized: .ScanContinue))
                prompt.addButton(withTitle: String(localized: .Cancel))
                guard await presentAlert(prompt) == .alertFirstButtonReturn else { return }

                CGRequestScreenCaptureAccess()
                guard CGPreflightScreenCaptureAccess() else {
                    let settings = NSAlert()
                    settings.messageText = title
                    settings.informativeText = String(localized: .ScanCapturePermissionRequired)
                    settings.addButton(withTitle: String(localized: .OpenSettings))
                    settings.addButton(withTitle: String(localized: .Cancel))
                    if await presentAlert(settings) == .alertFirstButtonReturn,
                       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                    return
                }
            }

            switch Scanner.scanQRCodeFromScreen() {
            case .found(let uri): importUri(url: uri)
            case .captureFailed: noticeTip(title: title, informativeText: String(localized: .ScanCaptureFailed))
            case .notFound: noticeTip(title: title, informativeText: String(localized: .ScanNoSupportedCode))
            }
        }
    }

    func shareQRCode() {
        guard let v2ray = AppState.shared.runningServer else {
            logger.info("v2ray config not found")
            noticeTip(title: "generate Qrcode fail", informativeText: "no available servers")
            return
        }
        ShareWindowManager.shared.openShareWindow(item: ProfileModel(from: v2ray))
    }

    func copyProxyExportCommand() {
        guard AppState.shared.runMode != .tun else {
            noticeTip(title: String(localized: .TunMode), informativeText: "Tun mode does not support HTTP/SOCKS proxy export")
            return
        }
        let httpPort = Int(getEffectiveHttpProxyPort())
        let socksPort = Int(getEffectiveSocksProxyPort())
        let command = "export HTTP_PROXY=http://127.0.0.1:\(httpPort);export HTTPS_PROXY=http://127.0.0.1:\(httpPort);export ALL_PROXY=socks5://127.0.0.1:\(socksPort)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: NSPasteboard.PasteboardType.string)
        noticeTip(title: "Copied", informativeText: "Proxy export command copied to clipboard")
    }

    @objc private func openCoreLogs(_ sender: NSMenuItem) {
        // 打开文件查看器并显示日志列表
        OpenLogs(logFilePath: coreLogFilePath)
    }

    @objc private func openTunLogs(_ sender: NSMenuItem) {
        // 打开 tun.log（sing-box 结构化日志）
        // run-tun.log（launchd stdout/stderr）仍会写入和轮转，仅在诊断中收集，不在此处弹出
        OpenLogs(logFilePath: tunLogFilePath)
    }

    @objc private func openHomeFolder(_ sender: NSMenuItem) {
        openInFinder(path: AppHomePath)
    }

    @objc private func clearLogs(_ sender: NSMenuItem) {
        // Defer the alert until the menu has fully dismissed. Showing a modal
        // alert during menu action processing can create nested AppKit modal
        // loops that interfere with SwiftUI / AttributeGraph updates.
        DispatchQueue.main.async {
            Task { @MainActor in
                let alert = NSAlert()
                alert.messageText = String(localized: .ClearAllLogs)
                alert.informativeText = String(localized: .ClearAllLogsConfirm)
                alert.alertStyle = .warning
                alert.addButton(withTitle: String(localized: .Confirm))
                alert.addButton(withTitle: String(localized: .Cancel))

                if await presentAlert(alert) == .alertFirstButtonReturn {
                    LogRotation.clearAllLogs()
                    noticeTip(title: String(localized: .ClearAllLogs), informativeText: String(localized: .LogsCleared))
                }
            }
        }
    }

    @objc private func toggleRunning(_ sender: NSMenuItem) {
        // 延迟到菜单关闭后，避免 AttributeGraph 重入
        DispatchQueue.main.async {
            Task { @MainActor in
                await AppState.shared.toggleCore()
            }
        }
    }

    @objc private func quitClicked(_ sender: NSMenuItem) {
        NSApplication.shared.terminate(self)
    }

    @objc private func openPreferenceGeneral(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .setting
        NavigationState.shared.settingTab = .general
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openPreferenceSubscribe(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .subscription
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openPreferencePac(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .setting
        NavigationState.shared.settingTab = .pac
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openRoutingTab(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .routing
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openServerTab(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .server
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func openCombinationTab(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .combination
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func switchCombination(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String else {
            logger.info("switchCombination err")
            return
        }
        logger.info("switchCombination: \(uuid)")
        DispatchQueue.main.async {
            Task { @MainActor in
                await AppState.shared.switchCombination(uuid: uuid)
            }
        }
    }

    @objc private func openDiagnostics(_ sender: NSMenuItem) {
        NavigationState.shared.mainTab = .diagnostic
        MainWindowManager.shared.openMainWindow()
    }

    @objc private func switchServer(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String else {
            logger.info("switchServer err")
            return
        }
        logger.info("switchServer: \(uuid)")
        DispatchQueue.main.async {
            Task { @MainActor in
                await AppState.shared.switchServer(uuid: uuid)
            }
        }
    }

    @objc private func switchRouting(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String else {
            logger.info("switchRouting err")
            return
        }
        logger.info("switchRouting: \(uuid)")
        DispatchQueue.main.async {
            Task { @MainActor in
                await AppState.shared.switchRouting(uuid: uuid)
            }
        }
    }

    @objc private func goHelp(_ sender: NSMenuItem) {
        guard let url = URL(string: "https://github.com/yanue/v2rayu/issues") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func switchRunMode(_ sender: NSMenuItem) {
        guard let modeRaw = sender.representedObject as? String, let mode = RunMode(rawValue: modeRaw) else {
            logger.info("switchRunMode err")
            return
        }
        logger.info("switchRunMode: \(mode.rawValue)")
        DispatchQueue.main.async {
            Task { @MainActor in
                await AppState.shared.switchRunMode(mode: mode)
            }
        }
    }

    @objc private func checkForUpdate(_ sender: NSMenuItem) {
        versionController.checkForUpdates(showWindow: true)
    }

    @objc private func generateQrcode(_ sender: NSMenuItem) {
        shareQRCode()
    }

    @objc private func copyExportCommand(_ sender: NSMenuItem) {
        copyProxyExportCommand()
    }

    @objc private func scanQrcode(_ sender: NSMenuItem) {
        scanQRCode()
    }

    @objc private func ImportFromPasteboard(_ sender: NSMenuItem) {
        importFromPasteboard()
    }

    @objc private func pingSpeed(_ sender: NSMenuItem) {
        pingSpeedTest()
    }

    @objc private func viewCoreConfig(_ sender: Any) {
        openConfigFile()
    }

    @objc private func viewTunConfig(_ sender: Any) {
        openTunConfigFile()
    }

    @objc private func viewPacFile(_ sender: Any) {
        openPacFile()
    }

    @objc private func terminateApp() {
        NSApp.terminate(self)
    }

    // MARK: - Helpers

    private func coloredDotImage(color: NSColor, size: NSSize, filled: Bool = true) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        if filled {
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
        } else {
            color.withAlphaComponent(0.4).setStroke()
            NSBezierPath(ovalIn: rect).stroke()
        }
        image.unlockFocus()
        return image
    }
}
