import Foundation
import Network

actor TunHandler {
    static let shared = TunHandler()

    let tunHelperDaemon = "yanue.v2rayu.tun-helper"
    struct RecoveryBudget {
        private var attempts: [Date] = []
        private var failures = 0

        mutating func delay(at now: Date) -> TimeInterval? {
            attempts.removeAll { now.timeIntervalSince($0) >= 120 }
            failures = min(failures, attempts.count)
            guard failures < 3 else { return nil }
            guard let last = attempts.last else { return 0 }
            let interval = failures > 1 ? 16.0 : 8.0
            let cooldown = attempts.count >= 3 ? 120 - now.timeIntervalSince(attempts[0]) : 0
            return max(0, cooldown, interval - now.timeIntervalSince(last))
        }

        mutating func record(at now: Date, failed: Bool) {
            attempts.append(now)
            failures = failed ? failures + 1 : 0
        }
    }

    struct RecoveryActions: Sendable {
        var wait: @Sendable () async -> Bool = { await TunHandler.waitForNetworkReady() }
        var sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
        var rebuild: @Sendable (Int, Bool, Bool) async -> V2rayLaunch.RecoveryResult = {
            await V2rayLaunch.shared.rebuildTun(session: $0, reloadXray: $1, wake: $2)
        }
        var stop: @Sendable (Int, Bool) async -> Void = {
            await V2rayLaunch.shared.endRecovery(session: $0, configuration: $1)
        }
    }

    private let actions: RecoveryActions
    private var wakePending = false
    private var budget = RecoveryBudget()
    private var session = 0
    private var recoveryTask: Task<Void, Never>?
    private var networkChanged = false
    private(set) var waitingForNetwork = false
    private var sleeping = false
    private var lastCoreRestart: Date?
    private var deferredCoreRestart: Task<Void, Never>?
    private(set) var activeNetwork: PhysicalNetwork?

    /// tun-helper 存活检测: LaunchDaemon 为 KeepAlive=false, 意外退出后无人拉起,
    /// 表现为 UI 显示 TUN 运行而流量不再走代理。仅在 start 成功后到 stop 之间运行。
    private var watchdogTask: Task<Void, Never>?
    private let watchdogInterval: TimeInterval = 5
    /// 代理核心 SOCKS 端口连续不可达的检测次数。需连续 2 次（≥5s）才判定退出,
    /// 避免切换服务器等主动重启核心的几秒内误判。
    private var coreUnreachableTicks = 0
    /// 每次开启/停止检测递增; 已取消的旧检测任务在 await 之后恢复执行时据此退出
    private var watchdogGeneration = 0
    /// 每隔若干次存活检测做一次网页登录检测（约 60s）: 发现登录过期等情况时暂停 TUN
    private var captiveTick = 0
    private let captiveCheckEveryTicks = 12

    init(actions: RecoveryActions = RecoveryActions()) {
        self.actions = actions
    }

    // MARK: - Start

    enum StartResult { case started, invalidConfig, unavailable }

    func start(plan: TunConfigHandler.DnsPlan) async -> StartResult {
        await stop()
        do {
            let jsonText = TunConfigHandler.buildTunConfig(plan: plan)
            try jsonText.write(to: URL(fileURLWithPath: TunConfigFilePath), atomically: true, encoding: .utf8)
            logger.info("create tun config ok, path: \(TunConfigFilePath)")
        } catch {
            logger.error("TUN config write failed")
            return .unavailable
        }
        guard await startDaemon() else {
            do {
                _ = try runCommand(at: getCoreFile(mode: .SingBox), with: ["check", "-c", TunConfigFilePath])
            } catch CommandExecutionError.executionFailed {
                logger.error("TUN configuration check failed")
                return .invalidConfig
            } catch {
                logger.warning("TUN configuration check unavailable")
            }
            return .unavailable
        }
        activeNetwork = plan.network
        return .started
    }

    private func startDaemon() async -> Bool {
        do {
            let output = try runCommand(at: "/usr/bin/sudo", with: ["-n", "/bin/launchctl", "start", tunHelperDaemon])
            logger.info("startTunHelper done: \(output)")
        } catch let error {
            logger.info("startTunHelper failed: \(error), trigger install")
            await AppInstaller.shared.forceInstall(reason: "startTunHelper failed: \(error)")
            do {
                let output = try runCommand(at: "/usr/bin/sudo", with: ["-n", "/bin/launchctl", "start", tunHelperDaemon])
                logger.info("startTunHelper retry done: \(output)")
            } catch {
                logger.info("startTunHelper retry failed: \(error)")
                return false
            }
        }

        guard await waitForDaemonRunning() else {
            logger.error("startTunHelper: process not found after launchctl start")
            return false
        }
        logger.info("startTunHelper: process confirmed running")
        return true
    }

    // MARK: - Stop

    func stop() async {
        // 主动停止（模式切换/睡眠/重建/退出）前先停检测, 避免误判为意外退出
        stopWatchdog()
        activeNetwork = nil
        guard isDaemonRunning() else {
            logger.info("stopTunHelper: not running, skip")
            return
        }
        do {
            _ = try runCommand(at: "/usr/bin/sudo", with: ["-n", "/bin/launchctl", "stop", tunHelperDaemon])
            logger.info("stopTunHelper: sent stop, waiting for exit")
        } catch let error {
            if error.localizedDescription.contains("password is required") {
                logger.info("stopTunHelper skipped: sudo not configured, run install first")
                return
            } else {
                logger.info("stopTunHelper failed: \(error)")
            }
        }
        await waitForDaemonExit()
        if isDaemonRunning() {
            logger.warning("stopTunHelper: process still running, sending SIGKILL via launchctl")
            do {
                _ = try runCommand(at: "/usr/bin/sudo", with: ["-n", "/bin/launchctl", "kill", "SIGKILL", "system/\(tunHelperDaemon)"])
                await waitForDaemonExit()
            } catch {
                logger.info("stopTunHelper: launchctl kill failed: \(error)")
            }
        }
    }

    // MARK: - Daemon Status

    var isRunning: Bool {
        isDaemonRunning()
    }

    static func daemonPID(fromLaunchctlPrint output: String) -> Int? {
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("pid =") else { continue }

            let value = trimmed
                .dropFirst("pid =".count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let pid = Int(value), pid > 0 {
                return pid
            }
        }
        return nil
    }

    private func daemonPID() -> Int? {
        guard let output = try? runCommand(
            at: "/bin/launchctl",
            with: ["print", "system/\(tunHelperDaemon)"]
        ) else {
            return nil
        }
        return Self.daemonPID(fromLaunchctlPrint: output)
    }

    private func isDaemonRunning() -> Bool {
        daemonPID() != nil
    }

    private func waitForDaemonRunning(timeout: TimeInterval = 8) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isDaemonRunning() { return true }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return isDaemonRunning()
    }

    private func waitForDaemonExit(timeout: TimeInterval = 6) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !isDaemonRunning() { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    // MARK: - Watchdog

    func startWatchdog() {
        coreUnreachableTicks = 0
        captiveTick = 0
        watchdogTask?.cancel()
        watchdogGeneration += 1
        let generation = watchdogGeneration
        watchdogTask = Task { [watchdogInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(watchdogInterval * 1_000_000_000))
                if Task.isCancelled { return }
                if await self.checkHealth(generation: generation) { return }
            }
        }
    }

    private func stopWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
        watchdogGeneration += 1
    }

    /// 检测任务仍是当前这一轮, 且没有重建在进行
    func isCurrentWatchdog(_ generation: Int) -> Bool {
        generation == watchdogGeneration && watchdogTask != nil && recoveryTask == nil
    }

    func resetRecovery(sleep: Bool = false) {
        session += 1
        sleeping = sleep
        wakePending = sleep
        recoveryTask?.cancel()
        recoveryTask = nil
        deferredCoreRestart?.cancel()
        deferredCoreRestart = nil
        lastCoreRestart = nil
        waitingForNetwork = false
        budget = RecoveryBudget()
        networkChanged = false
    }

    func isCurrent(_ expected: Int) -> Bool {
        expected == session && !sleeping
    }

    /// 检查 tun-helper 与代理核心是否存活。
    /// 核心退出后 TUN 仍在, 但流量转给不存在的 SOCKS 端口, 同样表现为全部断网。
    private func checkHealth(generation: Int) async -> Bool {
        guard isCurrentWatchdog(generation) else { return false }
        captiveTick += 1
        if captiveTick >= captiveCheckEveryTicks, isDaemonRunning() {
            captiveTick = 0
            let expected = session
            if await CaptivePortal.shouldPause(), isCurrent(expected), isCurrentWatchdog(generation) {
                Task { await V2rayLaunch.shared.pauseTunForCaptivePortal(session: expected, watchdog: generation) }
                return false
            }
        }
        let what: String
        if isDaemonRunning() {
            // 切换服务器/路由等主动重载核心期间端口会短暂不可达, 不计入
            if await V2rayLaunch.shared.isBusy {
                coreUnreachableTicks = 0
                return false
            }
            let coreAlive = await TCPConnectivity.canConnect(host: "127.0.0.1", port: getEffectiveSocksProxyPort(), timeout: 1)
            guard isCurrentWatchdog(generation) else { return false }
            coreUnreachableTicks = coreAlive ? 0 : coreUnreachableTicks + 1
            guard coreUnreachableTicks >= 2, isCurrentWatchdog(generation), !(await V2rayLaunch.shared.isBusy) else { return false }
            what = "proxy core"
        } else {
            // 二次确认, 排除 launchctl 状态瞬时抖动
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard isCurrentWatchdog(generation), !isDaemonRunning() else { return false }
            what = "tun-helper"
        }
        let (turnOn, mode) = await MainActor.run { (AppState.shared.v2rayTurnOn, AppState.shared.runMode) }
        guard isCurrentWatchdog(generation) else { return false }
        guard turnOn, mode == .tun else {
            stopWatchdog()
            return true
        }

        requestRecovery(reason: what)
        return false
    }

    func rebuildAfterNetworkChange(reason: String) async {
        let expected = session
        let (on, mode) = await MainActor.run { (AppState.shared.v2rayTurnOn, AppState.shared.runMode) }
        guard on, isCurrent(expected) else { return }
        if mode == .tun {
            requestRecovery(reason: reason, network: true)
        } else {
            guard deferredCoreRestart == nil else { return }
            deferredCoreRestart = Task {
                defer { if session == expected { deferredCoreRestart = nil } }
                if let lastCoreRestart {
                    let delay = 8 - Date().timeIntervalSince(lastCoreRestart)
                    if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                }
                guard isCurrent(expected), !Task.isCancelled else { return }
                guard await Self.waitForNetworkReady(), isCurrent(expected), !Task.isCancelled else { return }
                lastCoreRestart = Date()
                await V2rayLaunch.shared.restartAfterPathChange(session: expected, mode: mode)
            }
        }
    }

    func wake() {
        guard sleeping else { return }
        sleeping = false
        requestRecovery(reason: "wake", network: true)
    }

    @discardableResult
    func requestRecovery(reason: String, network: Bool = false) -> Task<Void, Never>? {
        guard !sleeping, network || !waitingForNetwork else { return nil }
        waitingForNetwork = false
        networkChanged = networkChanged || network
        if let recoveryTask { return recoveryTask }
        let expected = session
        recoveryTask = Task { await recover(session: expected, reason: reason) }
        return recoveryTask
    }

    private func recover(session expected: Int, reason: String) async {
        defer { if session == expected { recoveryTask = nil } }
        while isCurrent(expected), !Task.isCancelled {
            guard let delay = budget.delay(at: Date()) else {
                await actions.stop(expected, false)
                return
            }
            if delay > 0 {
                logger.info("TUN session=\(expected) retryIn=\(delay)s")
                await actions.sleep(delay)
            }
            guard isCurrent(expected), !Task.isCancelled else { return }
            let pendingReload = networkChanged
            networkChanged = false
            let ready = await actions.wait()
            guard isCurrent(expected), !Task.isCancelled else { return }
            let pid = daemonPID() ?? 0
            logger.info("TUN session=\(expected) trigger=\(reason) ready=\(ready) pid=\(pid)")
            guard ready else {
                if networkChanged { continue }
                waitingForNetwork = true
                return
            }
            let reload = pendingReload || networkChanged
            networkChanged = false
            let outcome = await actions.rebuild(expected, reload, wakePending)
            guard isCurrent(expected) else { return }
            logger.info("TUN session=\(expected) outcome=\(String(describing: outcome))")
            switch outcome {
            case .cancelled: return
            case .captive:
                wakePending = false
                budget.record(at: Date(), failed: false)
                return
            case .configuration:
                await actions.stop(expected, true)
                return
            case .temporary:
                budget.record(at: Date(), failed: true)
                networkChanged = networkChanged || reload
            case .started:
                wakePending = false
                budget.record(at: Date(), failed: false)
                if !networkChanged || PhysicalNetwork.current() == activeNetwork {
                    networkChanged = false
                    return
                }
            }
        }
    }

    private static func hasPhysicalPath(_ path: NWPath) -> Bool {
        path.status == .satisfied && path.availableInterfaces.contains {
            $0.type != .loopback && !$0.name.hasPrefix("utun")
        }
    }

    private static func waitForNetworkReady(timeout: TimeInterval = 15) async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        let ready = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let flag = ResumeFlag()
            monitor.pathUpdateHandler = { path in
                if Self.hasPhysicalPath(path) {
                    Task {
                        await flag.tryResumeBool(cont, result: true)
                    }
                }
            }
            monitor.start(queue: DispatchQueue(label: "net.yanue.V2rayU.tunNetworkReady"))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                Task {
                    await flag.tryResumeBool(cont, result: false)
                }
            }
        }
        guard ready else { return false }

        try? await Task.sleep(for: .seconds(1.5))
        return !Task.isCancelled && hasPhysicalPath(monitor.currentPath)
    }
}
