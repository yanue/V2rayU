import Foundation
import Network

enum XrayCapabilityKind: String, CaseIterable, Codable {
    case inboundProtocol = "Inbound"
    case outboundProtocol = "Outbound"
    case transportMethod = "Transport"
    case transportSecurity = "Security"
    case additionalConfig = "Additional"
    case flow = "Flow"
}

enum CapabilityRulesCore: String, Codable {
    case xray
    case singbox = "sing-box"

    var bundledFileName: String {
        switch self {
        case .xray:
            return "xray-capability-rules"
        case .singbox:
            return "singbox-capability-rules"
        }
    }
}

enum CapabilityRuleStatus: String, Codable {
    case supported
    case legacy
    case compatibility
    case unsupported
    case removed
    case pendingReview
}

enum CapabilityRuleAppSupportLevel: String, Codable {
    case supported
    case advisory
    case unsupported
}

struct CapabilityRuleAppSupport: Codable {
    let level: CapabilityRuleAppSupportLevel
    let note: String
}

struct CapabilityEvidence: Codable {
    let id: String
    let kind: String
    let statement: String
    let sourceTitle: String
    let sourceURL: String
    let sourceVersion: String?
    let sourceDate: String?
    let quote: String
    let reviewedAt: String?
    let note: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case statement
        case sourceTitle
        case sourceVersion
        case sourceDate
        case quote
        case reviewedAt
        case note
        case sourceURL
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case sourceURL
    }

    private enum SnakeCaseCodingKeys: String, CodingKey {
        case sourceURL = "source_url"
    }

    // JSONDecoder.keyDecodingStrategy = .convertFromSnakeCase 会把
    // JSON 中的 `source_url` 转换为内部 key `sourceUrl`（注意：仅首字母大写，
    // 不是 `sourceURL`），导致默认 CodingKeys/LegacyCodingKeys/SnakeCaseCodingKeys
    // 都匹配不到，从而触发整份 JSON 解码失败。这里增加一个兜底匹配。
    private enum ConvertedSnakeCaseCodingKeys: String, CodingKey {
        case sourceURL = "sourceUrl"
    }

    init(id: String, kind: String, statement: String, sourceTitle: String, sourceURL: String, sourceVersion: String?, sourceDate: String?, quote: String, reviewedAt: String?, note: String?) {
        self.id = id
        self.kind = kind
        self.statement = statement
        self.sourceTitle = sourceTitle
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
        self.sourceDate = sourceDate
        self.quote = quote
        self.reviewedAt = reviewedAt
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let snakeCaseContainer = try decoder.container(keyedBy: SnakeCaseCodingKeys.self)
        let convertedContainer = try decoder.container(keyedBy: ConvertedSnakeCaseCodingKeys.self)

        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        statement = try container.decode(String.self, forKey: .statement)
        sourceTitle = try container.decode(String.self, forKey: .sourceTitle)
        if let value = try snakeCaseContainer.decodeIfPresent(String.self, forKey: .sourceURL) {
            sourceURL = value
        } else if let value = try convertedContainer.decodeIfPresent(String.self, forKey: .sourceURL) {
            sourceURL = value
        } else {
            sourceURL = try legacyContainer.decode(String.self, forKey: .sourceURL)
        }
        sourceVersion = try container.decodeIfPresent(String.self, forKey: .sourceVersion)
        sourceDate = try container.decodeIfPresent(String.self, forKey: .sourceDate)
        quote = try container.decode(String.self, forKey: .quote)
        reviewedAt = try container.decodeIfPresent(String.self, forKey: .reviewedAt)
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }
}

struct CapabilityRulePayload: Codable {
    let type: CapabilityRuleStatus
    let legacyMin: String?
    let calendarMin: String?
    let removedAt: String?
    let note: String
}

struct CapabilityPayload: Codable {
    let key: String
    let displayName: String
    let kind: XrayCapabilityKind
    let docsPath: String?
    let rule: CapabilityRulePayload
    let appSupport: CapabilityRuleAppSupport?
    let evidence: [CapabilityEvidence]?
}

struct CapabilityRulesDocument: Codable {
    let schemaVersion: Int
    let core: CapabilityRulesCore
    let latestReviewedVersion: String?
    let capabilities: [CapabilityPayload]
}

enum CapabilityRulesSourceKind {
    case overrideFile
    case bundledFile
    case swiftFallback
    case unavailable
}

struct CapabilityRulesStatusSnapshot {
    let core: CapabilityRulesCore
    let sourceKind: CapabilityRulesSourceKind
    let path: String?
    let latestReviewedVersion: String?
    let capabilityCount: Int
}

struct CapabilityRulesUpdateResult: Sendable {
    let targetDirectory: String
    let xrayCapabilityCount: Int
    let singboxCapabilityCount: Int

    var message: String {
        "Capability rules updated in \(targetDirectory)\nXray: \(xrayCapabilityCount), Sing-Box: \(singboxCapabilityCount)"
    }
}

enum CapabilityRulesUpdateError: LocalizedError {
    case invalidBaseURL(String)
    case unexpectedHTTPStatus(URL, Int)
    case invalidDocument(URL, String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value):
            return "Invalid capability-rules base URL: \(value)"
        case .unexpectedHTTPStatus(let url, let statusCode):
            return "Capability rules download failed (\(statusCode)): \(url.absoluteString)"
        case .invalidDocument(let url, let reason):
            return "Invalid capability rules at \(url.absoluteString): \(reason)"
        }
    }
}

enum CapabilityRulesLoader {
    private static let bundleSubdirectory = "capability-rules"
    private static let primaryOverrideDirectoryName = "capability-rules"
    private static let supportedSchemaVersions: Set<Int> = [1, 2, 3, 4]

    // 多线程安全: LatencyTestRunner 并发调用 loadDetailed，用 NSLock 保护 cache 避免 Dictionary 数据竞争
    private static let cacheLock = NSLock()
    private static nonisolated(unsafe) var cache: [CapabilityRulesCore: (document: CapabilityRulesDocument, url: URL, sourceKind: CapabilityRulesSourceKind)] = [:]

    static func load(core: CapabilityRulesCore) -> CapabilityRulesDocument? {
        loadDetailed(core: core)?.document
    }

    // 远程更新后清空 cache，保证下次读取拿到新文件
    static func invalidateCache() {
        cacheLock.withLock { cache = [:] }
    }

    /// 首次启动时把 bundle 内的 rules 拷贝到 ~/.V2rayU/capability-rules/
    /// 保证重装或清空目录后也有初始副本，避免旧版损坏文件阻塞 bundle fallback
    static func seedOverrideIfNeeded() {
        let fm = FileManager.default
        let overrideDir = URL(fileURLWithPath: overrideDirectoryPath(), isDirectory: true)
        guard !fm.fileExists(atPath: overrideDir.path) else { return }
        guard let bundleDir = Bundle.main.url(forResource: "capability-rules", withExtension: nil) else { return }

        do {
            try fm.createDirectory(at: overrideDir, withIntermediateDirectories: true)
            let items = try fm.contentsOfDirectory(at: bundleDir, includingPropertiesForKeys: nil)
            for item in items where item.pathExtension == "json" {
                let dest = overrideDir.appendingPathComponent(item.lastPathComponent)
                try fm.copyItem(at: item, to: dest)
            }
            logger.info("capability rules seeded to \(overrideDir.path)")
        } catch {
            logger.warning("capability rules seed failed: \(error.localizedDescription)")
        }
    }

    /// 启动时检查更新，7 天内只检查一次
    static func checkForUpdatesIfNeeded() {
        let autoInterval: TimeInterval = 24 * 3600
        let lastUpdate = UserDefaults.standard.double(forKey: UserDefaults.KEY.capabilityRulesUpdateDate.rawValue)
        let elapsed = Date.now.timeIntervalSince1970 - lastUpdate
        guard lastUpdate == 0 || elapsed > autoInterval else { return }

        Task {
            let trimmed = UserDefaults.get(forKey: .capabilityRulesBaseURL, defaultValue: defaultCapabilityRulesBaseURL)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseURL = trimmed.isEmpty ? defaultCapabilityRulesBaseURL : trimmed
            do {
                _ = try await updateFromRemote(baseURL: baseURL)
                UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: UserDefaults.KEY.capabilityRulesUpdateDate.rawValue)
                logger.info("capability rules auto-updated from \(baseURL)")
            } catch {
                logger.warning("capability rules auto-update failed: \(error.localizedDescription)")
            }
        }
    }

    static func status(core: CapabilityRulesCore) -> CapabilityRulesStatusSnapshot {
        if let loaded = loadDetailed(core: core) {
            return CapabilityRulesStatusSnapshot(
                core: core,
                sourceKind: loaded.sourceKind,
                path: loaded.url.path,
                latestReviewedVersion: loaded.document.latestReviewedVersion,
                capabilityCount: loaded.document.capabilities.count
            )
        }

        switch core {
        case .xray:
            return CapabilityRulesStatusSnapshot(
                core: core,
                sourceKind: .swiftFallback,
                path: nil,
                latestReviewedVersion: nil,
                capabilityCount: XraySupportCatalog.builtInCapabilities.count
            )
        case .singbox:
            return CapabilityRulesStatusSnapshot(
                core: core,
                sourceKind: .unavailable,
                path: nil,
                latestReviewedVersion: nil,
                capabilityCount: 0
            )
        }
    }

    static func overrideDirectoryPath() -> String {
        URL(fileURLWithPath: AppHomePath)
            .appendingPathComponent(primaryOverrideDirectoryName, isDirectory: true)
            .path
    }

    static func updateFromRemote(baseURL: String) async throws -> CapabilityRulesUpdateResult {
        let xrayURL = try remoteRulesURL(baseURL: baseURL, fileName: CapabilityRulesCore.xray.bundledFileName)
        let singboxURL = try remoteRulesURL(baseURL: baseURL, fileName: CapabilityRulesCore.singbox.bundledFileName)

        let xray = try await downloadAndValidateRules(from: xrayURL, expectedCore: .xray)
        let singbox = try await downloadAndValidateRules(from: singboxURL, expectedCore: .singbox)

        let targetDirectory = URL(fileURLWithPath: overrideDirectoryPath(), isDirectory: true)
        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        try xray.data.write(
            to: targetDirectory.appendingPathComponent("\(CapabilityRulesCore.xray.bundledFileName).json"),
            options: .atomic
        )
        try singbox.data.write(
            to: targetDirectory.appendingPathComponent("\(CapabilityRulesCore.singbox.bundledFileName).json"),
            options: .atomic
        )

        invalidateCache()
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: UserDefaults.KEY.capabilityRulesUpdateDate.rawValue)
        return CapabilityRulesUpdateResult(
            targetDirectory: targetDirectory.path,
            xrayCapabilityCount: xray.document.capabilities.count,
            singboxCapabilityCount: singbox.document.capabilities.count
        )
    }

    private static func loadDetailed(core: CapabilityRulesCore) -> (document: CapabilityRulesDocument, url: URL, sourceKind: CapabilityRulesSourceKind)? {
        // 持锁读取 cache，避免与 invalidateCache 或其他并发读写的竞争
        if let cached = cacheLock.withLock({ cache[core] }) {
            return cached
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        for candidate in candidateURLs(for: core) {
            guard FileManager.default.fileExists(atPath: candidate.url.path) else {
                continue
            }
            do {
                let data = try Data(contentsOf: candidate.url)
                let document = try decoder.decode(CapabilityRulesDocument.self, from: data)
                guard supportedSchemaVersions.contains(document.schemaVersion), document.core == core, !document.capabilities.isEmpty else {
                    logger.warning("capability rules invalid: \(candidate.url.path)")
                    continue
                }
                let result = (document, candidate.url, candidate.sourceKind)
                cacheLock.withLock { cache[core] = result } // 持锁写入 cache
                return result
            } catch {
                logger.warning("capability rules load failed: \(candidate.url.path) error=\(error.localizedDescription)")
            }
        }
        return nil
    }

    private static func candidateURLs(for core: CapabilityRulesCore) -> [(url: URL, sourceKind: CapabilityRulesSourceKind)] {
        var urls: [(url: URL, sourceKind: CapabilityRulesSourceKind)] = []
        let fileName = core.bundledFileName

        let overrideURL = URL(fileURLWithPath: AppHomePath)
            .appendingPathComponent(primaryOverrideDirectoryName, isDirectory: true)
            .appendingPathComponent("\(fileName).json", isDirectory: false)
        urls.append((overrideURL, .overrideFile))

        if let bundleURL = Bundle.main.url(forResource: fileName, withExtension: "json", subdirectory: bundleSubdirectory) {
            urls.append((bundleURL, .bundledFile))
        }

        return urls
    }

    private static func remoteRulesURL(baseURL: String, fileName: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = trimmed.hasSuffix("/") ? "" : "/"
        guard let url = URL(string: "\(trimmed)\(separator)\(fileName).json"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw CapabilityRulesUpdateError.invalidBaseURL(baseURL)
        }
        return url
    }

    private static func downloadAndValidateRules(from url: URL, expectedCore: CapabilityRulesCore) async throws -> (data: Data, document: CapabilityRulesDocument) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw CapabilityRulesUpdateError.unexpectedHTTPStatus(url, httpResponse.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let document = try decoder.decode(CapabilityRulesDocument.self, from: data)
        try validateRemoteDocument(document, expectedCore: expectedCore, sourceURL: url)
        return (data, document)
    }

    private static func validateRemoteDocument(_ document: CapabilityRulesDocument, expectedCore: CapabilityRulesCore, sourceURL: URL) throws {
        guard supportedSchemaVersions.contains(document.schemaVersion) else {
            throw CapabilityRulesUpdateError.invalidDocument(sourceURL, "schemaVersion must be 1, 2, 3, or 4")
        }
        guard document.core == expectedCore else {
            throw CapabilityRulesUpdateError.invalidDocument(sourceURL, "core mismatch: \(document.core.rawValue) != \(expectedCore.rawValue)")
        }
        guard !document.capabilities.isEmpty else {
            throw CapabilityRulesUpdateError.invalidDocument(sourceURL, "capabilities must be a non-empty array")
        }
        for (index, capability) in document.capabilities.enumerated() {
            if let evidence = capability.evidence, evidence.isEmpty {
                throw CapabilityRulesUpdateError.invalidDocument(sourceURL, "capability[\(index)].evidence must be non-empty when present")
            }
        }
    }
}

enum XrayFeatureAvailability {
    case supported
    case advisory(reason: String)
    case unsupported(reason: String)
    case unknown(reason: String)
}

struct XraySupportRule {
    let status: CapabilityRuleStatus
    let legacyMin: XrayVersion?
    let calendarMin: XrayVersion?
    let removedAt: XrayVersion?
    let note: String

    static func supported(note: String, legacyMin: XrayVersion? = nil, calendarMin: XrayVersion? = nil, removedAt: XrayVersion? = nil) -> XraySupportRule {
        XraySupportRule(status: .supported, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt, note: note)
    }

    static func legacy(note: String, legacyMin: XrayVersion? = nil, calendarMin: XrayVersion? = nil, removedAt: XrayVersion? = nil) -> XraySupportRule {
        XraySupportRule(status: .legacy, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt, note: note)
    }

    static func compatibility(note: String, legacyMin: XrayVersion? = nil, calendarMin: XrayVersion? = nil, removedAt: XrayVersion? = nil) -> XraySupportRule {
        XraySupportRule(status: .compatibility, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt, note: note)
    }

    static func removed(note: String, legacyMin: XrayVersion? = nil, calendarMin: XrayVersion? = nil, removedAt: XrayVersion? = nil) -> XraySupportRule {
        XraySupportRule(status: .removed, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt, note: note)
    }

    static func pendingReview(note: String) -> XraySupportRule {
        XraySupportRule(status: .pendingReview, legacyMin: nil, calendarMin: nil, removedAt: nil, note: note)
    }


    func describe() -> String {
        let statusText: String
        switch status {
        case .supported:
            statusText = "当前主线支持功能"
        case .legacy:
            statusText = "历史/兼容功能"
        case .compatibility:
            statusText = "兼容映射功能"
        case .unsupported:
            statusText = "当前应用/核心组合不支持功能"
        case .removed:
            statusText = "已移除功能"
        case .pendingReview:
            statusText = "待核对功能"
        }

        var parts: [String] = [statusText]
        if let legacyMin {
            parts.append("旧语义版本 >= \(legacyMin.description)")
        }
        if let calendarMin {
            parts.append("日期版本 >= \(calendarMin.description)")
        }
        if let removedAt {
            parts.append("< \(removedAt.description)")
        }
        return "\(parts.joined(separator: "，"))。\(note)"
    }

    func evaluate(version: XrayVersion?, featureName: String) -> XrayFeatureAvailability {
        if let boundaryResult = evaluateVersionBounds(version: version, featureName: featureName) {
            return boundaryResult
        }

        switch status {
        case .supported, .compatibility:
            return .supported
        case .legacy:
            return .advisory(reason: note)
        case .unsupported:
            return .unsupported(reason: note)
        case .removed:
            if let version, let removedAt {
                return .advisory(reason: "\(featureName) 在较新版本已被标记为 removed（>= \(removedAt.description)）；当前版本 \(version.description) 仍可能可用。\(note)")
            }
            return .unsupported(reason: "\(featureName) 已被当前功能支持规则标记为 removed。\(note)")
        case .pendingReview:
            return .advisory(reason: note)
        }
    }

    private func evaluateVersionBounds(version: XrayVersion?, featureName: String) -> XrayFeatureAvailability? {
        guard legacyMin != nil || calendarMin != nil || removedAt != nil else {
            return nil
        }
        guard let version else {
            return .unknown(reason: "无法识别当前 Xray-core 版本，无法判断 \(featureName) 的版本边界。\(note)")
        }
        if let removedAt, version >= removedAt {
            let removalText = status == .removed ? "已被移除" : "在当前兼容规则中不建议继续使用"
            return .unsupported(reason: "\(featureName) 在 Xray-core \(version.description) 已落入受限区间（>= \(removedAt.description)），该功能\(removalText)。\(note)")
        }
        if version.isCalendarStyle {
            if let calendarMin, version < calendarMin {
                return .unsupported(reason: "\(featureName) 需要日期版本 >= \(calendarMin.description)。\(note)")
            }
        } else if let legacyMin, version < legacyMin {
            return .unsupported(reason: "\(featureName) 需要旧语义版本 >= \(legacyMin.description)。\(note)")
        }
        return nil
    }
}

struct XrayCapabilityDefinition {
    let key: String
    let displayName: String
    let kind: XrayCapabilityKind
    let rule: XraySupportRule
    let docsPath: String?
    let evidence: [CapabilityEvidence]

    init(key: String, displayName: String, kind: XrayCapabilityKind, rule: XraySupportRule, docsPath: String?, evidence: [CapabilityEvidence] = []) {
        self.key = key
        self.displayName = displayName
        self.kind = kind
        self.rule = rule
        self.docsPath = docsPath
        self.evidence = evidence
    }
}

extension XraySupportRule {
    init?(payload: CapabilityRulePayload) {
        let legacyMin = payload.legacyMin.flatMap(XrayVersion.init)
        let calendarMin = payload.calendarMin.flatMap(XrayVersion.init)
        let removedAt = payload.removedAt.flatMap(XrayVersion.init)
        switch payload.type {
        case .supported:
            self = .supported(note: payload.note, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt)
        case .legacy:
            self = .legacy(note: payload.note, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt)
        case .compatibility:
            self = .compatibility(note: payload.note, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt)
        case .unsupported:
            self = XraySupportRule(status: .unsupported, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt, note: payload.note)
        case .removed:
            self = .removed(note: payload.note, legacyMin: legacyMin, calendarMin: calendarMin, removedAt: removedAt)
        case .pendingReview:
            self = .pendingReview(note: payload.note)
        }
    }
}

extension XrayCapabilityDefinition {
    init?(payload: CapabilityPayload) {
        guard let rule = XraySupportRule(payload: payload.rule) else {
            return nil
        }
        self.init(
            key: payload.key,
            displayName: payload.displayName,
            kind: payload.kind,
            rule: rule,
            docsPath: payload.docsPath,
            evidence: payload.evidence ?? []
        )
    }
}

struct XrayCompatibilityIssue {
    let capability: XrayCapabilityDefinition
    let availability: XrayFeatureAvailability

    var isBlocking: Bool {
        switch availability {
        case .unsupported, .unknown:
            return true
        case .supported, .advisory:
            return false
        }
    }

    var message: String {
        switch availability {
        case .supported:
            return ""
        case .advisory(let reason):
            return "• [提示][\(capability.kind.rawValue)] \(capability.displayName)：\(reason)"
        case .unsupported(let reason):
            return "• [不兼容][\(capability.kind.rawValue)] \(capability.displayName)：\(reason)"
        case .unknown(let reason):
            return "• [待确认][\(capability.kind.rawValue)] \(capability.displayName)：\(reason)"
        }
    }
}

struct XrayCoreCompatibilityDecision {
    let coreType: CoreType
    let warningMessage: String?
    let issues: [XrayCompatibilityIssue]
    let canLaunch: Bool

    /// 兼容此配置所需的最小核心版本（从 blocking issue 的规则中提取）
    var minimumRequiredVersion: String? {
        let blocking = issues.filter { $0.isBlocking }
        switch coreType {
        case .XrayCore:
            let versions = blocking.compactMap { $0.capability.rule.legacyMin }
            return versions.max()?.description
        case .SingBox:
            let versions = blocking.compactMap { $0.capability.rule.legacyMin }
            return versions.max()?.description
        }
    }

    /// 已移除特性的最大兼容版本上限（取 blocking issues 中最小的 removedAt）
    var maximumCompatibleVersion: String? {
        let blocking = issues.filter { $0.isBlocking }
        let removedAts = blocking.compactMap { $0.capability.rule.removedAt }
        return removedAts.min()?.description
    }
}

enum SingboxFallbackCompatibility {
    static func incompatibilityReasons(for profile: ProfileEntity) -> [String] {
        SingboxFallbackResolver.incompatibilityReasons(for: profile)
    }
}

enum XraySupportCatalog {
    static let builtInCapabilities: [XrayCapabilityDefinition] = [
        // MARK: Inbound protocols
        XrayCapabilityDefinition(key: "inbound.tunnel", displayName: "Tunnel (dokodemo-door) inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/tunnel.html"),
        XrayCapabilityDefinition(key: "inbound.http", displayName: "HTTP inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/http.html"),
        XrayCapabilityDefinition(key: "inbound.shadowsocks", displayName: "Shadowsocks inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/shadowsocks.html"),
        XrayCapabilityDefinition(key: "inbound.socks", displayName: "SOCKS inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/socks.html"),
        XrayCapabilityDefinition(key: "inbound.trojan", displayName: "Trojan inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/trojan.html"),
        XrayCapabilityDefinition(key: "inbound.vless", displayName: "VLESS inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/vless.html"),
        XrayCapabilityDefinition(key: "inbound.vmess", displayName: "VMess inbound", kind: .inboundProtocol, rule: .supported(note: "官方入站协议列表可见。"), docsPath: "/config/inbounds/vmess.html"),
        XrayCapabilityDefinition(key: "inbound.wireguard", displayName: "WireGuard inbound", kind: .inboundProtocol, rule: .supported(note: "当前官方入站协议列表明确列出。"), docsPath: "/config/inbounds/wireguard.html"),
        XrayCapabilityDefinition(key: "inbound.hysteria", displayName: "Hysteria2 inbound", kind: .inboundProtocol, rule: .supported(note: "当前官方入站协议列表明确列出。"), docsPath: "/config/inbounds/hysteria.html"),
        XrayCapabilityDefinition(key: "inbound.tun", displayName: "TUN inbound", kind: .inboundProtocol, rule: .supported(note: "当前官方入站协议列表明确列出。"), docsPath: "/config/inbounds/tun.html"),

        XrayCapabilityDefinition(key: "inbound.mixed", displayName: "Mixed (HTTP+SOCKS) inbound", kind: .inboundProtocol, rule: .supported(note: "Xray-core 官方入站协议列表未列出 mixed 类型，但代码实现自 v24.12.31 起以 socks 别名形式支持（commit 5af9068）。经 Build/tests/test-mixed-inbound.sh 批量测试验证：v1.8.4～v24.12.18 报 unknown config id: mixed，v24.12.31+ 正常接受。", calendarMin: XrayVersion(24, 12, 31)), docsPath: nil),

        // MARK: Outbound protocols
        XrayCapabilityDefinition(key: "outbound.blackhole", displayName: "Blackhole outbound", kind: .outboundProtocol, rule: .supported(note: "26.12.22 起生成 freedom + firewall 阻断规则。"), docsPath: "/config/outbounds/blackhole.html"),
        XrayCapabilityDefinition(key: "outbound.dns", displayName: "DNS outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/dns.html"),
        XrayCapabilityDefinition(key: "outbound.freedom", displayName: "Freedom outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/freedom.html"),
        XrayCapabilityDefinition(key: "outbound.http", displayName: "HTTP outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/http.html"),
        XrayCapabilityDefinition(key: "outbound.loopback", displayName: "Loopback outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表明确列出。"), docsPath: "/config/outbounds/loopback.html"),
        XrayCapabilityDefinition(key: "outbound.shadowsocks", displayName: "Shadowsocks outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/shadowsocks.html"),
        XrayCapabilityDefinition(key: "outbound.socks", displayName: "SOCKS outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/socks.html"),
        XrayCapabilityDefinition(key: "outbound.trojan", displayName: "Trojan outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/trojan.html"),
        XrayCapabilityDefinition(key: "outbound.vless", displayName: "VLESS outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/vless.html"),
        XrayCapabilityDefinition(key: "outbound.vmess", displayName: "VMess outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表可见。"), docsPath: "/config/outbounds/vmess.html"),
        XrayCapabilityDefinition(key: "outbound.vless.encryption", displayName: "VLESS Encryption（encryption 非 none）", kind: .outboundProtocol, rule: .supported(note: "VLESS Encryption（ML-KEM-768 抗量子加密，如 mlkem768x25519plus...）由 Xray-core v25.8.29 首次引入（PR #5067），v25.8.31 调整了 1-RTT padding 参数格式，按 v25.8.31 作为最低版本；旧语义版本不支持。sing-box 不支持 VLESS Encryption，不能回退。", legacyMin: XrayVersion(9, 9, 9), calendarMin: XrayVersion(25, 8, 31)), docsPath: "/config/outbounds/vless.html"),
        XrayCapabilityDefinition(key: "outbound.plaintext", displayName: "公网明文 VLESS/Trojan 或无加密 VMess/Shadowsocks", kind: .outboundProtocol, rule: .removed(note: "请使用 TLS、REALITY、VLESS Encryption 或与服务端匹配的加密方式。", removedAt: XrayVersion(26, 7, 11)), docsPath: nil),
        XrayCapabilityDefinition(key: "outbound.vmess.alterId", displayName: "VMess alterId > 0（旧版 MD5 认证）", kind: .outboundProtocol, rule: .removed(note: "Xray-core 自 v1.8.12 起移除了 Legacy VMess alterId（旧版 MD5 认证），仅支持 AEAD（alterId = 0）。如需使用 alterId > 0，请使用 v1.8.5 或更早版本。", legacyMin: XrayVersion(1, 8, 5), removedAt: XrayVersion(1, 8, 12)), docsPath: nil),
        XrayCapabilityDefinition(key: "outbound.anytls", displayName: "AnyTLS outbound", kind: .outboundProtocol, rule: XraySupportRule(status: .unsupported, legacyMin: nil, calendarMin: nil, removedAt: nil, note: "V2rayU 当前未实现 Xray-core AnyTLS outbound 配置生成；按 capability rule 自动选择 sing-box。"), docsPath: nil),
        XrayCapabilityDefinition(key: "outbound.naive", displayName: "Naive outbound", kind: .outboundProtocol, rule: XraySupportRule(status: .unsupported, legacyMin: nil, calendarMin: nil, removedAt: nil, note: "Xray-core/V2rayU 当前没有 naive outbound 配置生成；按 capability rule 自动选择 sing-box。"), docsPath: nil),
        XrayCapabilityDefinition(key: "outbound.tuic", displayName: "TUIC outbound", kind: .outboundProtocol, rule: XraySupportRule(status: .unsupported, legacyMin: nil, calendarMin: nil, removedAt: nil, note: "Xray-core 没有 TUIC outbound；按 capability rule 自动选择 sing-box。"), docsPath: nil),
        XrayCapabilityDefinition(key: "outbound.wireguard", displayName: "WireGuard outbound", kind: .outboundProtocol, rule: .supported(note: "当前官方出站协议列表明确列出。"), docsPath: "/config/outbounds/wireguard.html"),
        XrayCapabilityDefinition(key: "outbound.hysteria", displayName: "Hysteria2 outbound", kind: .outboundProtocol,             rule: .supported(note: "Xray-core 在 v26.1.23 新增 hysteria2 outbound 支持。日历版本 < 26.1.23 不支持。", legacyMin: XrayVersion(9, 9, 9), calendarMin: XrayVersion(26, 1, 23)), docsPath: "/config/outbounds/hysteria.html"),

        // MARK: Transport methods
        XrayCapabilityDefinition(key: "transport.raw", displayName: "RAW transport", kind: .transportMethod, rule: .supported(note: "当前官方 transport 主列表可见；RAW 为曾经 TCP transport 的新名称。"), docsPath: "/config/transports/raw.html"),
        XrayCapabilityDefinition(key: "transport.tcpAlias", displayName: "TCP (RAW alias)", kind: .transportMethod, rule: .compatibility(note: "V2rayU 当前节点模型仍以 tcp 表示 RAW；官方当前文档使用 RAW 命名。"), docsPath: "/config/transports/raw.html"),
        XrayCapabilityDefinition(
            key: "transport.xhttp",
            displayName: "XHTTP transport",
            kind: .transportMethod,
            rule: .supported(note: "经兼容性测试验证，XHTTP 在 v24.10.31 及之后版本稳定可用；早期版本（v1.8.24/v24.9.30）的 XHTTP 实现存在启动超时缺陷，已从支持列表中排除。", legacyMin: XrayVersion(9, 9, 9), calendarMin: XrayVersion(24, 10, 31), removedAt: nil),
            docsPath: "/config/transports/xhttp.html",
            evidence: [
                CapabilityEvidence(
                    id: "release-v25.4.30-xhttp-default-mode",
                    kind: "releaseNote",
                    statement: "Xray-core v25.4.30 的 release note 已明确讨论 XHTTP 的默认行为变化，可确认 XHTTP 在新历版本线中已是实际存在且持续维护的 transport；这条证据用于支持功能存在与持续演进，不单独声明精确首发版本。",
                    sourceTitle: "Xray-core v25.4.30 release notes",
                    sourceURL: "https://github.com/XTLS/Xray-core/releases/tag/v25.4.30",
                    sourceVersion: "25.4.30",
                    sourceDate: "2025-04-30",
                    quote: "XHTTP TLS 默认改为 packet-up，XHTTP REALITY 默认仍为 stream-one",
                    reviewedAt: "2026-05-18",
                    note: "来自当前仓库内的 release 分析整理，原始来源为对应 GitHub release 页面。"
                )
            ]
        ),
        XrayCapabilityDefinition(key: "transport.mkcp", displayName: "mKCP transport", kind: .transportMethod, rule: .supported(note: "Xray-core v26.2.6 起 mKCP 启动超时/端口不可用，疑似已移除或需要适配。遗留版本和 v26.1.23 及之前的日历版本均正常工作。", removedAt: XrayVersion(26, 2, 6)), docsPath: "/config/transports/mkcp.html"),
        XrayCapabilityDefinition(key: "transport.grpc", displayName: "gRPC transport", kind: .transportMethod, rule: .supported(note: "当前官方 transport 主列表仍明确列出，因此 V2rayU 不再将其视为已下架功能。"), docsPath: "/config/transports/grpc.html"),
        XrayCapabilityDefinition(key: "transport.websocket", displayName: "WebSocket transport", kind: .transportMethod, rule: .supported(note: "当前官方 transport 主列表仍明确列出，因此 V2rayU 不再将其视为已下架功能。"), docsPath: "/config/transports/websocket.html"),
        XrayCapabilityDefinition(key: "transport.httpupgrade", displayName: "HTTPUpgrade transport", kind: .transportMethod, rule: .supported(note: "当前官方 transport 主列表明确列出。"), docsPath: "/config/transports/httpupgrade.html"),
        XrayCapabilityDefinition(key: "transport.hysteria", displayName: "Hysteria2 transport", kind: .transportMethod,             rule: .supported(note: "Xray-core 在 v26.1.23 新增 hysteria2 transport 支持。日历版本 < 26.1.23 不支持。", legacyMin: XrayVersion(9, 9, 9), calendarMin: XrayVersion(26, 1, 23)), docsPath: "/config/transports/hysteria.html"),

        // MARK: Legacy or compatibility items
        XrayCapabilityDefinition(key: "transport.h2", displayName: "HTTP/2 transport", kind: .transportMethod,             rule: .supported(note: "Xray-core v24.12.18 移除了 HTTP/2 transport，迁移至 XHTTP stream-one H2 & H3。旧版本（<24.12.18）仍支持 h2 transport。", removedAt: XrayVersion(24, 12, 18)), docsPath: "/config/transports/h2.html"),
        XrayCapabilityDefinition(key: "transport.quic", displayName: "QUIC transport", kind: .transportMethod, rule: .supported(note: "Xray-core v24.9.30 移除了 QUIC transport，迁移至 XHTTP stream-one H3。旧版本（<24.9.30）仍支持 quic transport。", removedAt: XrayVersion(24, 9, 30)), docsPath: "/config/transports/quic.html"),
        XrayCapabilityDefinition(key: "transport.domainsocket", displayName: "Domain Socket transport", kind: .transportMethod, rule: .compatibility(note: "当前官方 transport 主列表未单列 Domain Socket；V2rayU 仅按现有模型做兼容保留。"), docsPath: nil),

        // MARK: Transport security / additional config
        XrayCapabilityDefinition(key: "security.none", displayName: "No extra transport security", kind: .transportSecurity, rule: .compatibility(note: "无 TLS/REALITY 时的默认情况，不在官方 transport security 主列表单列。"), docsPath: nil),
        XrayCapabilityDefinition(key: "security.reality", displayName: "REALITY", kind: .transportSecurity, rule: .supported(note: "当前官方 transport security 主列表明确列出。"), docsPath: "/config/transports/reality.html"),
        XrayCapabilityDefinition(key: "security.tls", displayName: "TLS", kind: .transportSecurity, rule: .supported(note: "当前官方 transport security 主列表明确列出。"), docsPath: "/config/transports/tls.html"),
        XrayCapabilityDefinition(
            key: "security.tls.allowInsecure",
            displayName: "TLS allowInsecure",
            kind: .transportSecurity,
            rule: .removed(note: "Xray-core 自 26.1.31 移除 allowInsecure，并于 UTC 2026-06-01 00:00 起硬禁用；请改用 pinnedPeerCertSha256（应用会自动获取证书指纹），获取失败或 Hysteria2 将回退 Sing-Box。", removedAt: XrayVersion(26, 1, 31)),
            docsPath: "/config/transports/tls.html",
            evidence: [
                CapabilityEvidence(
                    id: "release-v26.2.6-allowinsecure-removed",
                    kind: "releaseNote",
                    statement: "Xray-core v26.2.6 release note 明确移除 allowInsecure，迁移到 pinnedPeerCertSha256 / verifyPeerCertByName，并设延时自动禁用至 UTC 2026-06-01。",
                    sourceTitle: "Xray-core v26.2.6 release notes",
                    sourceURL: "https://github.com/XTLS/Xray-core/releases/tag/v26.2.6",
                    sourceVersion: "26.2.6",
                    sourceDate: "2026-02-06",
                    quote: "TLS 移除了 allowInsecure 配置项，请使用 pinnedPeerCertSha256 和 verifyPeerCertByName 代替",
                    reviewedAt: "2026-06-01",
                    note: "首次移除见 v26.1.31；hy2 自签 + pinnedPeerCertSha256 失效见 issue #5655。"
                )
            ]
        ),
        XrayCapabilityDefinition(key: "additional.finalmask", displayName: "FinalMask", kind: .additionalConfig, rule: .supported(note: "当前官方 additional config 主列表明确列出。"), docsPath: "/config/transports/finalmask.html"),
        XrayCapabilityDefinition(key: "additional.sockopt", displayName: "Sockopt", kind: .additionalConfig, rule: .supported(note: "当前官方 additional config 主列表明确列出。"), docsPath: "/config/transports/sockopt.html"),

        // MARK: Flow - app-level compatibility notes
        XrayCapabilityDefinition(key: "flow.xtls-rprx-vision", displayName: "xtls-rprx-vision flow", kind: .flow, rule: .compatibility(note: "Flow 属 VLESS/XTLS 细分配置，当前并不在官方 transport 列表单列，V2rayU 暂不基于 docs 对其做硬版本校验。"), docsPath: "/config/inbounds/vless.html"),
        XrayCapabilityDefinition(key: "flow.xtls-rprx-vision-udp443", displayName: "xtls-rprx-vision-udp443 flow", kind: .flow, rule: .compatibility(note: "Flow 属 VLESS/XTLS 细分配置，当前并不在官方 transport 列表单列，V2rayU 暂不基于 docs 对其做硬版本校验。"), docsPath: "/config/inbounds/vless.html")
    ]

    static func allCapabilities() -> [XrayCapabilityDefinition] {
        if let document = CapabilityRulesLoader.load(core: .xray) {
            let configured = document.capabilities.compactMap(XrayCapabilityDefinition.init(payload:))
            if !configured.isEmpty {
                return configured
            }
        }
        return builtInCapabilities
    }

    static func definitions(for kind: XrayCapabilityKind) -> [XrayCapabilityDefinition] {
        allCapabilities().filter { $0.kind == kind }
    }

    /// Check whether a specific capability is supported by the current core version
    static func isSupported(key: String) -> Bool {
        guard let definition = capability(forKey: key) else { return true }
        let version = XrayCompatibilityResolver.currentVersion()
        return evaluate(definition: definition, version: version) == nil
    }

    static func definition(forOutbound protocol: V2rayProtocolOutbound) -> XrayCapabilityDefinition? {
        switch `protocol` {
        case .freedom:
            return capability(forKey: "outbound.freedom")
        case .blackhole:
            return capability(forKey: "outbound.blackhole")
        case .dns:
            return capability(forKey: "outbound.dns")
        case .http:
            return capability(forKey: "outbound.http")
        case .socks:
            return capability(forKey: "outbound.socks")
        case .shadowsocks:
            return capability(forKey: "outbound.shadowsocks")
        case .vmess:
            return capability(forKey: "outbound.vmess")
        case .vless:
            return capability(forKey: "outbound.vless")
        case .trojan:
            return capability(forKey: "outbound.trojan")
        case .hysteria2:
            return capability(forKey: "outbound.hysteria")
        case .anytls:
            return capability(forKey: "outbound.anytls")
        case .naive:
            return capability(forKey: "outbound.naive")
        case .tuic:
            return capability(forKey: "outbound.tuic")
        case .wireguard:
            return capability(forKey: "outbound.wireguard")
        }
    }

    static func definition(forTransport network: V2rayStreamNetwork) -> XrayCapabilityDefinition? {
        switch network {
        case .tcp:
            return capability(forKey: "transport.tcpAlias")
        case .kcp:
            return capability(forKey: "transport.mkcp")
        case .quic:
            return capability(forKey: "transport.quic")
        case .domainsocket:
            return capability(forKey: "transport.domainsocket")
        case .ws:
            return capability(forKey: "transport.websocket")
        case .h2:
            return capability(forKey: "transport.h2")
        case .grpc:
            return capability(forKey: "transport.grpc")
        case .xhttp:
            return capability(forKey: "transport.xhttp")
        case .hysteria2:
            return capability(forKey: "transport.hysteria")
        }
    }

    static func definition(forSecurity security: V2rayStreamSecurity) -> XrayCapabilityDefinition? {
        switch security {
        case .none:
            return capability(forKey: "security.none")
        case .tls:
            return capability(forKey: "security.tls")
        case .reality:
            return capability(forKey: "security.reality")
        case .xtls:
            return capability(forKey: "security.tls")
        }
    }

    static func definition(forFlow flow: String) -> XrayCapabilityDefinition? {
        switch flow {
        case "xtls-rprx-vision":
            return capability(forKey: "flow.xtls-rprx-vision")
        case "xtls-rprx-vision-udp443":
            return capability(forKey: "flow.xtls-rprx-vision-udp443")
        default:
            return nil
        }
    }

    static func capability(forKey key: String) -> XrayCapabilityDefinition? {
        allCapabilities().first { $0.key == key } ?? builtInCapabilities.first { $0.key == key }
    }

    static func evaluate(definition: XrayCapabilityDefinition, version: XrayVersion?) -> XrayCompatibilityIssue? {
        let availability = definition.rule.evaluate(version: version, featureName: definition.displayName)
        switch availability {
        case .supported:
            return nil
        case .advisory, .unsupported, .unknown:
            return XrayCompatibilityIssue(capability: definition, availability: availability)
        }
    }
}

enum SingboxFallbackResolver {
    private struct RequiredCapability {
        let key: String
        let displayName: String
        let kind: XrayCapabilityKind
    }

    /// 生成器已实现、但旧版规则文件里可能还没有的能力
    private static let builtInSupportedKeys: Set<String> = ["outbound.tuic", "outbound.wireguard"]

    static func incompatibilityReasons(for profile: ProfileEntity) -> [String] {
        guard let document = CapabilityRulesLoader.load(core: .singbox) else {
            return legacyFallbackReasons(for: profile)
        }

        let version = SingboxVersion(getSingboxVersion())
        let capabilities = Dictionary(uniqueKeysWithValues: document.capabilities.map { ($0.key, $0) })
        var reasons: [String] = []

        appendReasons(for: outboundRequirement(for: profile.protocol), capabilities: capabilities, version: version, reasons: &reasons)
        appendReasons(for: transportRequirement(for: profile.network), capabilities: capabilities, version: version, reasons: &reasons)
        appendReasons(for: securityRequirement(for: profile.security), capabilities: capabilities, version: version, reasons: &reasons)

        if !profile.flow.isEmpty {
            appendReasons(for: flowRequirement(for: profile.flow), capabilities: capabilities, version: version, reasons: &reasons)
        }

        if profile.network == .tcp && profile.headerType == .http {
            appendReasons(for: RequiredCapability(key: "additional.tcphttpheader", displayName: "TCP + HTTP header disguise", kind: .additionalConfig), capabilities: capabilities, version: version, reasons: &reasons)
        }

        if profile.network == .kcp {
            reasons.append("当前节点使用 KCP 传输，Sing-Box 不支持 KCP 协议，不能自动回退。")
        }

        if let reason = quicWithoutTlsReason(for: profile) {
            reasons.append(reason)
        }

        if let reason = vlessEncryptionReason(for: profile) {
            reasons.append(reason)
        }

        if profile.protocol == .vmess && profile.alterId > 0 {
            reasons.append("当前节点使用 VMess alterId > 0（旧版 MD5 认证），sing-box 不支持，Xray-core 自 v1.8.12 起也已移除。请使用 v1.8.5 或更早版本的 Xray-core，或将 alterId 改为 0（AEAD 模式）。")
        }

        return unique(reasons)
    }

    private static func appendReasons(for requirement: RequiredCapability?, capabilities: [String: CapabilityPayload], version: SingboxVersion?, reasons: inout [String]) {
        guard let requirement else {
            return
        }
        guard let capability = capabilities[requirement.key] else {
            // 已安装用户的本地规则文件在远程更新前没有新加的协议, 内置的直接放行
            if builtInSupportedKeys.contains(requirement.key) { return }
            reasons.append("Sing-Box 功能支持规则未声明 [\(requirement.kind.rawValue)] \(requirement.displayName)，无法安全自动回退。")
            return
        }
        reasons.append(contentsOf: Self.reasons(for: capability, version: version))
    }

    private static func reasons(for capability: CapabilityPayload, version: SingboxVersion?) -> [String] {
        var reasons: [String] = []

        if let coreReason = coreBlockingReason(for: capability, version: version) {
            reasons.append(coreReason)
        }

        if let appSupport = capability.appSupport {
            switch appSupport.level {
            case .supported, .advisory:
                break
            case .unsupported:
                reasons.append("Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：\(appSupport.note)")
            }
        }

        return reasons
    }

    private static func coreBlockingReason(for capability: CapabilityPayload, version: SingboxVersion?) -> String? {
        let minimumVersion = capability.rule.legacyMin.flatMap(SingboxVersion.init)
        let removedAt = capability.rule.removedAt.flatMap(SingboxVersion.init)

        if minimumVersion != nil || removedAt != nil {
            guard let version else {
                return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：无法识别当前 sing-box 版本，不能确认版本边界。\(capability.rule.note)"
            }
            if let removedAt, version >= removedAt {
                return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：当前版本 \(version.description) 已落入配置声明的受限区间（>= \(removedAt.description)）。\(capability.rule.note)"
            }
            if let minimumVersion, version < minimumVersion {
                return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：需要版本 >= \(minimumVersion.description)。\(capability.rule.note)"
            }
        }

        switch capability.rule.type {
        case .supported, .legacy, .compatibility:
            return nil
        case .unsupported:
            return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：当前状态为 unsupported，不能作为安全自动回退目标。\(capability.rule.note)"
        case .removed:
            return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：当前状态为 removed，不作为安全自动回退目标。\(capability.rule.note)"
        case .pendingReview:
            return "Sing-Box [\(capability.kind.rawValue)] \(capability.displayName)：当前状态为 pendingReview，缺少足够依据确认自动回退安全性。\(capability.rule.note)"
        }
    }

    private static func outboundRequirement(for protocol: V2rayProtocolOutbound) -> RequiredCapability? {
        switch `protocol` {
        case .freedom:
            return RequiredCapability(key: "outbound.freedom", displayName: "Direct outbound", kind: .outboundProtocol)
        case .blackhole:
            return RequiredCapability(key: "outbound.blackhole", displayName: "Block outbound", kind: .outboundProtocol)
        case .dns:
            return RequiredCapability(key: "outbound.dns", displayName: "DNS outbound", kind: .outboundProtocol)
        case .http:
            return RequiredCapability(key: "outbound.http", displayName: "HTTP outbound", kind: .outboundProtocol)
        case .socks:
            return RequiredCapability(key: "outbound.socks", displayName: "SOCKS outbound", kind: .outboundProtocol)
        case .shadowsocks:
            return RequiredCapability(key: "outbound.shadowsocks", displayName: "Shadowsocks outbound", kind: .outboundProtocol)
        case .vmess:
            return RequiredCapability(key: "outbound.vmess", displayName: "VMess outbound", kind: .outboundProtocol)
        case .vless:
            return RequiredCapability(key: "outbound.vless", displayName: "VLESS outbound", kind: .outboundProtocol)
        case .trojan:
            return RequiredCapability(key: "outbound.trojan", displayName: "Trojan outbound", kind: .outboundProtocol)
        case .hysteria2:
            return RequiredCapability(key: "outbound.hysteria2", displayName: "Hysteria2 outbound", kind: .outboundProtocol)
        case .anytls:
            return RequiredCapability(key: "outbound.anytls", displayName: "AnyTLS outbound", kind: .outboundProtocol)
        case .naive:
            return RequiredCapability(key: "outbound.naive", displayName: "Naive outbound", kind: .outboundProtocol)
        case .tuic:
            return RequiredCapability(key: "outbound.tuic", displayName: "TUIC outbound", kind: .outboundProtocol)
        case .wireguard:
            return RequiredCapability(key: "outbound.wireguard", displayName: "WireGuard outbound", kind: .outboundProtocol)
        }
    }

    private static func transportRequirement(for network: V2rayStreamNetwork) -> RequiredCapability? {
        switch network {
        case .tcp:
            return RequiredCapability(key: "transport.tcpAlias", displayName: "TCP transport", kind: .transportMethod)
        case .kcp:
            return RequiredCapability(key: "transport.kcp", displayName: "KCP transport", kind: .transportMethod)
        case .quic:
            return RequiredCapability(key: "transport.quic", displayName: "QUIC transport", kind: .transportMethod)
        case .domainsocket:
            return RequiredCapability(key: "transport.domainsocket", displayName: "Domain Socket transport", kind: .transportMethod)
        case .ws:
            return RequiredCapability(key: "transport.websocket", displayName: "WebSocket transport", kind: .transportMethod)
        case .h2:
            return RequiredCapability(key: "transport.h2", displayName: "HTTP transport", kind: .transportMethod)
        case .grpc:
            return RequiredCapability(key: "transport.grpc", displayName: "gRPC transport", kind: .transportMethod)
        case .xhttp:
            return RequiredCapability(key: "transport.xhttp", displayName: "XHTTP transport", kind: .transportMethod)
        case .hysteria2:
            return RequiredCapability(key: "transport.hysteria2", displayName: "Hysteria2 transport", kind: .transportMethod)
        }
    }

    private static func securityRequirement(for security: V2rayStreamSecurity) -> RequiredCapability? {
        switch security {
        case .none:
            return RequiredCapability(key: "security.none", displayName: "No extra transport security", kind: .transportSecurity)
        case .tls:
            return RequiredCapability(key: "security.tls", displayName: "TLS", kind: .transportSecurity)
        case .reality:
            return RequiredCapability(key: "security.reality", displayName: "REALITY", kind: .transportSecurity)
        case .xtls:
            return RequiredCapability(key: "security.xtls", displayName: "XTLS", kind: .transportSecurity)
        }
    }

    private static func flowRequirement(for flow: String) -> RequiredCapability? {
        switch flow {
        case "xtls-rprx-vision":
            return RequiredCapability(key: "flow.xtls-rprx-vision", displayName: "xtls-rprx-vision flow", kind: .flow)
        case "xtls-rprx-vision-udp443":
            return RequiredCapability(key: "flow.xtls-rprx-vision-udp443", displayName: "xtls-rprx-vision-udp443 flow", kind: .flow)
        default:
            return nil
        }
    }

    private static func unique(_ reasons: [String]) -> [String] {
        var seen: Set<String> = []
        return reasons.filter { seen.insert($0).inserted }
    }

    /// sing-box 的 V2Ray QUIC transport 强制要求标准 TLS（否则报 "quic: TLS required"）
    private static func quicWithoutTlsReason(for profile: ProfileEntity) -> String? {
        guard profile.network == .quic else { return nil }
        switch profile.security {
        case .tls:
            return nil
        case .none:
            return "当前节点使用 QUIC 传输但未启用 TLS，Sing-Box 的 QUIC 传输必须启用 TLS，不能自动回退。"
        default:
            return "当前节点使用 QUIC 传输 + \(profile.security.rawValue)，Sing-Box 的 QUIC 传输仅支持标准 TLS，不能自动回退。"
        }
    }

    /// sing-box 的 VLESS 出站只支持 encryption=none，不支持 VLESS Encryption（#1675）。
    /// 写在内置规则里：已安装用户的本地规则文件在远程更新前不含该项，仍需立即生效。
    private static func vlessEncryptionReason(for profile: ProfileEntity) -> String? {
        guard profile.usesVlessEncryption else { return nil }
        return "当前节点使用 VLESS Encryption（encryption 非 none），Sing-Box 不支持，不能自动回退；请使用 Xray-core v25.8.31 及以上版本。"
    }

    private static func legacyFallbackReasons(for profile: ProfileEntity) -> [String] {
        var reasons: [String] = []

        switch profile.protocol {
        case .http:
            reasons.append("当前节点使用 HTTP outbound，现有自动回退逻辑无法等价转换到 Sing-Box。")
        case .dns:
            reasons.append("当前节点使用 DNS outbound，现有自动回退逻辑无法等价转换到 Sing-Box。")
        default:
            break
        }

        switch profile.network {
        case .xhttp:
            reasons.append("当前节点使用 xhttp 传输，Sing-Box 回退路径暂无可用等价实现，不能直接自动切换。")
        case .kcp:
            reasons.append("当前节点使用 KCP 传输，Sing-Box 不支持 KCP 协议，不能自动回退。")
        default:
            break
        }

        if let reason = quicWithoutTlsReason(for: profile) {
            reasons.append(reason)
        }

        if let reason = vlessEncryptionReason(for: profile) {
            reasons.append(reason)
        }

        if profile.security == .xtls {
            reasons.append("当前节点使用 XTLS，现有自动回退逻辑未实现对应的 Sing-Box 配置转换。")
        }

        if profile.network == .tcp && profile.headerType == .http {
            reasons.append("当前节点使用 TCP + HTTP 伪装，现有自动回退逻辑未实现对应的 Sing-Box 配置转换。")
        }

        if profile.protocol == .vmess && profile.alterId > 0 {
            reasons.append("当前节点使用 VMess alterId > 0（旧版 MD5 认证），sing-box 不支持，Xray-core 自 v1.8.12 起也已移除。请使用 v1.8.5 或更早版本的 Xray-core，或将 alterId 改为 0（AEAD 模式）。")
        }

        return reasons
    }
}

enum XrayCompatibilityResolver {
    private static let capabilityRulesNotice = "当前兼容判定优先使用本地功能支持规则配置；若本地未提供，则回退到内置 Swift 默认值。"
    private static let defaultLatestReviewedCalendarVersion = XrayVersion(26, 12, 22)

    static func currentVersion() -> XrayVersion? {
        V2rayOutboundHandler.testCoreVersionOverride ?? XrayVersion(getCoreVersion())
    }

    private static func latestReviewedCalendarVersion() -> XrayVersion {
        if let configured = CapabilityRulesLoader.load(core: .xray)?.latestReviewedVersion,
           let version = XrayVersion(configured),
           version.isCalendarStyle {
            return version
        }
        return defaultLatestReviewedCalendarVersion
    }

    private static func forwardCompatibilityNotice(for version: XrayVersion?) -> String? {
        let latestReviewedCalendarVersion = latestReviewedCalendarVersion()
        guard let version, version.isCalendarStyle, version > latestReviewedCalendarVersion else {
            return nil
        }
        return "当前 Xray-core 版本 \(version.description) 高于功能支持规则最近一次核对的日期版本 \(latestReviewedCalendarVersion.description)。本次仍按配置中的开区间规则判定；如上游后续发生功能变更，需要更新功能支持规则配置。"
    }

    static func fullSupportList() -> [XrayCapabilityDefinition] {
        XraySupportCatalog.allCapabilities()
    }

    static func decision(for profile: ProfileEntity) -> XrayCoreCompatibilityDecision {
        switch profile.resolvedCoreSelection {
        case .auto:
            return automaticDecision(for: profile)
        case .xray:
            return xrayDecision(for: profile)
        case .singbox:
            return singboxDecision(for: profile)
        }
    }

    private static func automaticDecision(for profile: ProfileEntity) -> XrayCoreCompatibilityDecision {
        let version = currentVersion()
        let shortVersion = getCoreShortVersion()
        let forwardNotice = forwardCompatibilityNotice(for: version)
        let issues = xrayIssues(for: profile, version: version)

        if let issue = issues.first(where: { $0.capability.key == "outbound.plaintext" && $0.isBlocking }) {
            return XrayCoreCompatibilityDecision(coreType: .XrayCore,
                warningMessage: issue.message + "\n为避免明文传输，Auto 不会自动切换内核。请检查节点加密设置。",
                issues: issues, canLaunch: false)
        }

        if issues.isEmpty {
            return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: nil, issues: [], canLaunch: true)
        }

        let blockingIssues = issues.filter(\.isBlocking)
        let issueText = issues.map(\.message).joined(separator: "\n")
        let futureVersionText = forwardNotice.map { "\n\n\($0)" } ?? ""

        if blockingIssues.isEmpty {
            // 无非阻塞问题：检查 sing-box 是否能接管；能则静默切换，否则继续用 xray 并提示
            let fallbackReasons = SingboxFallbackCompatibility.incompatibilityReasons(for: profile)
            if fallbackReasons.isEmpty {
                return singboxFallbackDecision(for: profile, issues: issues)
            }
            let warningMessage = "当前节点与已安装的 Xray-core \(shortVersion) 存在以下兼容性提示：\n\n\(issueText)\n\n本次仍继续使用 Xray-core 启动。\n\n\(capabilityRulesNotice)\(futureVersionText)"
            return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: warningMessage, issues: issues, canLaunch: true)
        }

        let fallbackReasons = SingboxFallbackCompatibility.incompatibilityReasons(for: profile)
        if !fallbackReasons.isEmpty {
            let fallbackText = fallbackReasons.map { "• [回退受限] \($0)" }.joined(separator: "\n")
            let warningMessage = "当前节点与已安装的 Xray-core \(shortVersion) 存在以下不兼容项：\n\n\(issueText)\n\n此外，当前节点不能自动回退到 Sing-Box：\n\n\(fallbackText)\n\n请升级 Xray-core，或调整节点配置后重试。\n\n\(capabilityRulesNotice)\(futureVersionText)"
            return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: warningMessage, issues: issues, canLaunch: false)
        }

        return singboxFallbackDecision(for: profile, issues: issues)
    }

    private static func singboxFallbackDecision(for profile: ProfileEntity, issues: [XrayCompatibilityIssue]) -> XrayCoreCompatibilityDecision {
        var warningMessage: String?
        if profile.protocol == .vmess && profile.alterId > 0 {
            warningMessage = "VMess alterId > 0（旧版 MD5 认证）自 Xray-core v1.8.12 起已移除，sing-box 也不支持。请使用 v1.8.5 或更早版本的 Xray-core 以使用 alterId > 0，或将 alterId 改为 0（AEAD 模式）。"
        }
        return XrayCoreCompatibilityDecision(coreType: .SingBox, warningMessage: warningMessage, issues: issues, canLaunch: true)
    }

    private static func xrayDecision(for profile: ProfileEntity) -> XrayCoreCompatibilityDecision {
        let version = currentVersion()
        let shortVersion = getCoreShortVersion()
        let forwardNotice = forwardCompatibilityNotice(for: version)
        let issues = xrayIssues(for: profile, version: version)

        guard !issues.isEmpty else {
            return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: nil, issues: [], canLaunch: true)
        }

        let issueText = issues.map(\.message).joined(separator: "\n")
        let futureVersionText = forwardNotice.map { "\n\n\($0)" } ?? ""
        let blockingIssues = issues.filter(\.isBlocking)

        if blockingIssues.isEmpty {
            let warningMessage = "当前节点已手动选择 Xray-core；与已安装的 Xray-core \(shortVersion) 存在以下兼容性提示：\n\n\(issueText)\n\n本次仍继续使用 Xray-core 启动。\n\n\(capabilityRulesNotice)\(futureVersionText)"
            return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: warningMessage, issues: issues, canLaunch: true)
        }

        let warningMessage = "当前节点已手动选择 Xray-core，但与已安装的 Xray-core \(shortVersion) 存在以下不兼容项：\n\n\(issueText)\n\n请切换为 Auto/Sing-Box，升级 Xray-core，或调整节点配置后重试。\n\n\(capabilityRulesNotice)\(futureVersionText)"
        return XrayCoreCompatibilityDecision(coreType: .XrayCore, warningMessage: warningMessage, issues: issues, canLaunch: false)
    }

    private static func singboxDecision(for profile: ProfileEntity) -> XrayCoreCompatibilityDecision {
        let fallbackReasons = SingboxFallbackCompatibility.incompatibilityReasons(for: profile)
        guard fallbackReasons.isEmpty else {
            let fallbackText = fallbackReasons.map { "• [不兼容] \($0)" }.joined(separator: "\n")
            let warningMessage = "当前节点已手动选择 Sing-Box，但依据功能支持规则检测到以下不兼容项：\n\n\(fallbackText)\n\n请切换为 Auto/Xray，更新 Sing-Box 功能支持规则，或调整节点配置后重试。\n\n\(capabilityRulesNotice)"
            return XrayCoreCompatibilityDecision(coreType: .SingBox, warningMessage: warningMessage, issues: [], canLaunch: false)
        }

        return XrayCoreCompatibilityDecision(coreType: .SingBox, warningMessage: nil, issues: [], canLaunch: true)
    }

    private static func isPrivateServer(_ address: String, version: XrayVersion) -> Bool {
        let host = address.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        let legacy = version < XrayVersion(26, 10, 31)
        if let ipv6 = IPv6Address(host) {
            if let mapped = ipv6.asIPv4 { return isPrivateServer(mapped.debugDescription, version: version) }
            let bytes = ipv6.rawValue
            return ipv6.isLoopback || ipv6.isLinkLocal || bytes[0] & 0xfe == 0xfc ||
                (legacy && (ipv6.isMulticast || bytes.allSatisfy { $0 == 0 }))
        }
        if let ipv4 = IPv4Address(host) {
            let bytes = ipv4.rawValue
            switch (bytes[0], bytes[1], bytes[2]) {
            case (10, _, _), (127, _, _), (169, 254, _), (172, 16...31, _), (192, 168, _): return true
            case (0, _, _), (100, 64...127, _), (192, 0, 0), (192, 0, 2), (192, 88, 99),
                 (198, 18...19, _), (198, 51, 100), (203, 0, 113), (224..., _, _): return legacy
            default: return false
            }
        }
        let domain = host.hasSuffix(".") ? String(host.dropLast()) : host
        if domain.range(of: #"^[a-z]([a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil { return true }
        return ["lan", "localdomain", "example", "invalid", "localhost", "test", "local", "home.arpa", "internal"].contains {
            domain == $0 || domain.hasSuffix("." + $0)
        }
    }

    static func plaintextIssue(for profile: ProfileEntity, version: XrayVersion?) -> XrayCompatibilityIssue? {
        guard let version, let definition = XraySupportCatalog.capability(forKey: "outbound.plaintext"),
              let removedAt = definition.rule.removedAt, version >= removedAt else { return nil }
        switch profile.protocol {
        case .vless, .trojan:
            guard profile.security == .none, !profile.usesVlessEncryption,
                  !isPrivateServer(profile.address, version: version) else { return nil }
        case .vmess:
            guard ["none", "zero"].contains(profile.encryption.lowercased()) else { return nil }
        case .shadowsocks:
            guard ["none", "plain"].contains(profile.encryption.lowercased()) else { return nil }
        default: return nil
        }
        return XraySupportCatalog.evaluate(definition: definition, version: version)
    }

    private static func xrayIssues(for profile: ProfileEntity, version: XrayVersion?) -> [XrayCompatibilityIssue] {
        var issues: [XrayCompatibilityIssue] = []

        if let issue = plaintextIssue(for: profile, version: version) { issues.append(issue) }

        if let definition = XraySupportCatalog.definition(forOutbound: profile.protocol),
           let issue = XraySupportCatalog.evaluate(definition: definition, version: version) {
            issues.append(issue)
        }

        if let definition = XraySupportCatalog.definition(forTransport: profile.network),
           let issue = XraySupportCatalog.evaluate(definition: definition, version: version) {
            issues.append(issue)
        }


        if let definition = XraySupportCatalog.definition(forSecurity: profile.security),
           let issue = XraySupportCatalog.evaluate(definition: definition, version: version) {
            issues.append(issue)
        }

        if !profile.flow.isEmpty,
           let definition = XraySupportCatalog.definition(forFlow: profile.flow),
           let issue = XraySupportCatalog.evaluate(definition: definition, version: version) {
            issues.append(issue)
        }

        // Shadowsocks in Xray-core does not support TLS/REALITY/XTLS transport security
        if profile.protocol == .shadowsocks, profile.security != .none {
            if let definition = XraySupportCatalog.definition(forSecurity: profile.security) {
                issues.append(XrayCompatibilityIssue(
                    capability: definition,
                    availability: .unsupported(reason: "Xray-core 的 Shadowsocks 协议不支持 \(definition.displayName) 传输层安全（TLS/REALITY 仅适用于 VMess/VLESS/Trojan 等协议），将自动回退到 Sing-Box。")
                ))
            }
        }

        // VLESS Encryption 有最低版本要求；capability(forKey:) 会回退内置规则，旧的本地规则文件不含该项也能生效
        if profile.usesVlessEncryption,
           let definition = XraySupportCatalog.capability(forKey: "outbound.vless.encryption"),
           let issue = XraySupportCatalog.evaluate(definition: definition, version: version) {
            issues.append(issue)
        }

        if let issue = allowInsecureIssue(for: profile, version: version) {
            issues.append(issue)
        }

        if profile.protocol == .vmess && profile.alterId > 0,
           let definition = XraySupportCatalog.capability(forKey: "outbound.vmess.alterId") {
            issues.append(XrayCompatibilityIssue(
                capability: definition,
                availability: .unsupported(reason: "VMess alterId > 0（旧版 MD5 认证）自 Xray-core v1.8.12 起已移除，当前核心不支持。请使用 v1.8.5 或更早版本的 Xray-core 以使用 alterId > 0。")
            ))
        }

        return issues
    }

    // allowInsecure 在 Xray-core 26.1.31 被移除。新核心下：
    // - 已自动获取到 pinnedPeerCertSha256 的普通 TLS 节点 -> 可继续用 Xray（无 issue）。
    // - Hysteria2 -> 无法用 TCP tls ping 取证书，且 Xray hy2 自签 + pinnedPeerCertSha256 失效(#5655)，强制回退 Sing-Box。
    // - 其余未能取到指纹的节点 -> 阻塞，交由自动回退到 Sing-Box（sing-box 仍支持 insecure）。
    private static func allowInsecureIssue(for profile: ProfileEntity, version: XrayVersion?) -> XrayCompatibilityIssue? {
        guard profile.security == .tls, profile.allowInsecure else { return nil }
        // 仅 >= 26.1.31 的核心受影响；旧核心仍支持 allowInsecure。版本未知时按现代核心处理。
        if let version, version < xrayAllowInsecureRemovedVersion { return nil }
        guard let definition = XraySupportCatalog.capability(forKey: "security.tls.allowInsecure") else { return nil }
        let versionText = version?.description ?? "(未知版本)"

        if profile.protocol == .hysteria2 {
            return XrayCompatibilityIssue(capability: definition, availability: .unsupported(
                reason: "Hysteria2 在 Xray-core \(versionText) 无法用 allowInsecure 跳过证书校验（26.1.31 已移除），且无法自动获取其 QUIC 证书指纹、Xray hy2 自签 + pinnedPeerCertSha256 当前不可用（#5655）；将回退 Sing-Box。"))
        }

        let hasPin = !profile.pinnedPeerCertSha256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasPin { return nil }

        return XrayCompatibilityIssue(capability: definition, availability: .unsupported(
            reason: "allowInsecure 已在 Xray-core 26.1.31 移除；未能自动获取服务器证书指纹（pinnedPeerCertSha256），将回退 Sing-Box。请确认节点可达后重试 Ping 以重新获取。"))
    }
}

extension ProfileEntity {
    var resolvedCoreSelection: ProfileCoreSelection {
        if let coreType, coreType != .auto {
            return coreType
        }
        return CoreSelectionDefaults.selection(for: self.protocol)
    }

    func resolveCoreCompatibility() -> XrayCoreCompatibilityDecision {
        XrayCompatibilityResolver.decision(for: self)
    }

    /// VLESS 实际下发给核心的 encryption：空 / "auto" / "none"（不区分大小写）统一为 "none"，其余原样保留（如 mlkem768x25519plus...）
    var normalizedVlessEncryption: String {
        Self.normalizeVlessEncryption(encryption)
    }

    static func normalizeVlessEncryption(_ encryption: String) -> String {
        let value = encryption.trimmingCharacters(in: .whitespacesAndNewlines)
        // VLESS Encryption 的值都以 mlkem768x25519plus 开头；其他值（空 / auto / none，
        // 或从 vmess 改成 vless 后残留的 chacha20-poly1305 等）都按 none 处理，xray 本来也不接受这些值
        guard value.lowercased().hasPrefix("mlkem768x25519plus") else {
            return "none"
        }
        return value
    }

    /// 是否启用了 VLESS Encryption（#1675）：仅 Xray-core >= 25.8.31 支持，sing-box 不支持
    var usesVlessEncryption: Bool {
        `protocol` == .vless && normalizedVlessEncryption != "none"
    }
}
