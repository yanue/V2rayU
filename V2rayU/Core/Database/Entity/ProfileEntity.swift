//
//  ProfileEntity.swift
//  V2rayU
//
//  Created by yanue on 2024/12/2.
//

import GRDB
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct ProfileEntity: Codable, Identifiable, Equatable, Hashable, Transferable, TableRecord, FetchableRecord, PersistableRecord, IdColumnProtocol {
    // 公共属性
    var uuid: String // 唯一标识
    var remark: String // 备注
    var speed: Int = -1 // 速度
    var sort: Int = 0 // 排序
    var `protocol`: V2rayProtocolOutbound // 协议
    var network: V2rayStreamNetwork = .tcp // 网络: tcp, kcp, ws, domainsocket, xhttp, h2, grpc, quic
    var security: V2rayStreamSecurity = .none // 底层传输安全加密方式: none, tls, reality
    var subid: String // 订阅ID
    var address: String // 代理服务器地址
    var port: Int // 代理服务器端口
    var password: String // 密码: password(trojan,vmess,shadowsocks) | id(vmess,vless)
    var alterId: Int // vmess
    var encryption: String // 加密方式: security(trojan,vmess) | encryption(vless) | method(shadowsocks)
    var headerType: V2rayHeaderType = .none // 伪装类型: none, http, srtp, utp, wechat-video, dtls, wireguard
    var host: String // 请求域名: headers.Host(ws, h2) | host(xhttp)
    var path: String // 请求路径: path(ws, h2, xhttp) | serviceName(grpc) | key(quic) | seed(kcp)
    var allowInsecure: Bool = true // 允许不安全连接,默认true
    var pinnedPeerCertSha256: String = "" // 固定服务器叶子证书 SHA256(hex): 新核心(>=26.1.31)替代 allowInsecure,自动获取
    var flow: String = "" // 流控(xtls-rprx-vision | xtls-rprx-vision-udp443): 支持vless|trojan
    var sni: String = "" // sni即serverName(tls): tls|reality
    var alpn: V2rayStreamAlpn = .h2h1 // h3,h2,http1.1
    var fingerprint: V2rayStreamFingerprint = .chrome // 浏览器指纹: chrome, firefox, safari, edge, windows, android, ios
    var publicKey: String = "" // publicKey(reality): reality
    var shortId: String = "" // shortId(reality): reality
    var spiderX: String = "" // spiderX(reality): reality
    var extra: String = "" // xhttp额外字段extra
    var shareUri: String = "" // 原始分享链接(判断订阅是否更新)
    var serverIp: String = "" // 服务器IP
    var serverRegion: String = "" // 服务器IP归宿(国家代码)
    var downloadSpeed: Int = 0 // 下载测速结果, 字节/秒; 0 = 未测或失败
    var coreType: ProfileCoreSelection? = .auto // 核心选择: auto/xray/sing-box
    // 统计
    var totalUp: Int64 = 0 // 总上传
    var totalDown: Int64 = 0 // 总下载
    var todayUp: Int64 = 0 // 今日上传
    var todayDown: Int64 = 0 // 今日下载
    var lastUpdate: Date = Date() // 最后更新时间

    // Identifiable 协议的要求
    var id: String {
        return uuid
    }
    static var idColumn: Column { ProfileEntity.Columns.uuid }

    // 拖动排序
    static let draggableType = UTType(exportedAs: "net.yanue.V2rayU")
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: draggableType)
    }

    // 对应编码的 `CodingKeys` 枚举
    enum CodingKeys: String, CodingKey {
        case uuid, remark, speed, sort, `protocol`, subid, address, port, password, alterId, encryption, network, headerType, host, path, security, allowInsecure, pinnedPeerCertSha256, flow, sni, alpn, fingerprint, publicKey, shortId, spiderX, extra, shareUri, serverIp, serverRegion, downloadSpeed, coreType, totalUp, totalDown, todayUp, todayDown, lastUpdate
    }

    // 安全的 decode 辅助：支持 NULL 回退 + 未知枚举值回退
    private static func safeDecode<T: RawRepresentable & Decodable>(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys,
        fallback: T
    ) -> T where T.RawValue == String {
        if let raw = try? container.decodeIfPresent(String.self, forKey: key),
           let value = T(rawValue: raw) {
            return value
        }
        return fallback
    }

    private static func safeDecode<T: Decodable>(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys,
        fallback: T
    ) -> T {
        if let value = try? container.decodeIfPresent(T.self, forKey: key) {
            return value
        }
        return fallback
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try container.decode(String.self, forKey: .uuid)
        remark = Self.safeDecode(from: container, forKey: .remark, fallback: "")
        speed = Self.safeDecode(from: container, forKey: .speed, fallback: -1)
        sort = Self.safeDecode(from: container, forKey: .sort, fallback: 0)
        `protocol` = Self.safeDecode(from: container, forKey: .protocol, fallback: .freedom)
        subid = Self.safeDecode(from: container, forKey: .subid, fallback: "")
        address = Self.safeDecode(from: container, forKey: .address, fallback: "")
        port = Self.safeDecode(from: container, forKey: .port, fallback: 0)
        password = Self.safeDecode(from: container, forKey: .password, fallback: "")
        alterId = Self.safeDecode(from: container, forKey: .alterId, fallback: 0)
        encryption = Self.safeDecode(from: container, forKey: .encryption, fallback: "")
        network = Self.safeDecode(from: container, forKey: .network, fallback: .tcp)
        headerType = Self.safeDecode(from: container, forKey: .headerType, fallback: .none)
        host = Self.safeDecode(from: container, forKey: .host, fallback: "")
        path = Self.safeDecode(from: container, forKey: .path, fallback: "")
        security = Self.safeDecode(from: container, forKey: .security, fallback: .none)
        allowInsecure = Self.safeDecode(from: container, forKey: .allowInsecure, fallback: true)
        pinnedPeerCertSha256 = Self.safeDecode(from: container, forKey: .pinnedPeerCertSha256, fallback: "")
        flow = Self.safeDecode(from: container, forKey: .flow, fallback: "")
        sni = Self.safeDecode(from: container, forKey: .sni, fallback: "")
        alpn = Self.safeDecode(from: container, forKey: .alpn, fallback: .h2h1)
        fingerprint = Self.safeDecode(from: container, forKey: .fingerprint, fallback: .chrome)
        publicKey = Self.safeDecode(from: container, forKey: .publicKey, fallback: "")
        shortId = Self.safeDecode(from: container, forKey: .shortId, fallback: "")
        spiderX = Self.safeDecode(from: container, forKey: .spiderX, fallback: "")
        extra = Self.safeDecode(from: container, forKey: .extra, fallback: "")
        shareUri = Self.safeDecode(from: container, forKey: .shareUri, fallback: "")
        serverIp = Self.safeDecode(from: container, forKey: .serverIp, fallback: "")
        serverRegion = Self.safeDecode(from: container, forKey: .serverRegion, fallback: "")
        downloadSpeed = Self.safeDecode(from: container, forKey: .downloadSpeed, fallback: 0)
        if let raw = try? container.decodeIfPresent(String.self, forKey: .coreType) {
            coreType = ProfileCoreSelection(rawValue: raw) ?? .auto
        } else {
            coreType = nil
        }
        totalUp = Self.safeDecode(from: container, forKey: .totalUp, fallback: Int64(0))
        totalDown = Self.safeDecode(from: container, forKey: .totalDown, fallback: Int64(0))
        todayUp = Self.safeDecode(from: container, forKey: .todayUp, fallback: Int64(0))
        todayDown = Self.safeDecode(from: container, forKey: .todayDown, fallback: Int64(0))
        lastUpdate = Self.safeDecode(from: container, forKey: .lastUpdate, fallback: Date())
    }

    // 提供默认值的初始化器
    init(
        uuid: String = UUID().uuidString,
        remark: String = "",
        speed: Int = -1,
        sort: Int = 0,
        protocol: V2rayProtocolOutbound = .freedom,
        address: String = "",
        port: Int = 0,
        password: String = "",
        alterId: Int = 0,
        encryption: String = "",
        network: V2rayStreamNetwork = .tcp,
        headerType: V2rayHeaderType = .none,
        host: String = "",
        path: String = "",
        security: V2rayStreamSecurity = .none,
        allowInsecure: Bool = true,
        pinnedPeerCertSha256: String = "",
        subid: String = "",
        flow: String = "",
        sni: String = "",
        alpn: V2rayStreamAlpn = .h2h1,
        fingerprint: V2rayStreamFingerprint = .chrome,
        publicKey: String = "",
        shortId: String = "",
        spiderX: String = "",
        extra: String = "",
        shareUri: String = "",
        serverIp: String = "",
        serverRegion: String = "",
        downloadSpeed: Int = 0,
        coreType: ProfileCoreSelection? = .auto
    ) {
        self.uuid = uuid
        self.speed = speed
        self.sort = sort
        self.remark = remark
        self.protocol = `protocol`
        self.address = address
        self.port = port
        self.password = password
        self.alterId = alterId
        self.encryption = encryption
        self.network = network
        self.headerType = headerType
        self.host = host
        self.path = path
        self.security = security
        self.allowInsecure = allowInsecure
        self.pinnedPeerCertSha256 = pinnedPeerCertSha256
        self.subid = subid
        self.flow = flow
        self.sni = sni
        self.alpn = alpn
        self.fingerprint = fingerprint
        self.publicKey = publicKey
        self.shortId = shortId
        self.spiderX = spiderX
        self.extra = extra
        self.shareUri = shareUri
        self.serverIp = serverIp
        self.serverRegion = serverRegion
        self.downloadSpeed = downloadSpeed
        self.coreType = coreType
        self.totalUp = 0
        self.totalDown = 0
        self.todayUp = 0
        self.todayDown = 0

        // hysteria2 defaults: TLS + h3 + hysteria network
        if `protocol` == .hysteria2 {
            if security == .none { self.security = .tls }
            if alpn == .h2h1 { self.alpn = .h3 }
            self.network = .hysteria2
        } else if `protocol` == .anytls || `protocol` == .naive {
            if security == .none { self.security = .tls }
            self.network = .tcp
        } else if `protocol` == .wireguard {
            self.security = .none
            self.network = .tcp
        } else if `protocol` == .tuic {
            if security == .none { self.security = .tls }
            if alpn == .h2h1 { self.alpn = .h3 }
            self.network = .tcp
        }
    }

    // trim all string fields
    mutating func trimFields() {
        remark = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        subid = subid.trimmingCharacters(in: .whitespacesAndNewlines)
        address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        password = password.trimmingCharacters(in: .whitespacesAndNewlines)
        encryption = encryption.trimmingCharacters(in: .whitespacesAndNewlines)
        host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        flow = flow.trimmingCharacters(in: .whitespacesAndNewlines)
        sni = sni.trimmingCharacters(in: .whitespacesAndNewlines)
        publicKey = publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        shortId = shortId.trimmingCharacters(in: .whitespacesAndNewlines)
        spiderX = spiderX.trimmingCharacters(in: .whitespacesAndNewlines)
        extra = extra.trimmingCharacters(in: .whitespacesAndNewlines)
        shareUri = shareUri.trimmingCharacters(in: .whitespacesAndNewlines)
        serverIp = serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        serverRegion = serverRegion.trimmingCharacters(in: .whitespacesAndNewlines)
        pinnedPeerCertSha256 = pinnedPeerCertSha256.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 自定义表名
    static var databaseTableName: String {
        return "profile" // 设置你的表名
    }

    // 定义数据库列
    enum Columns {
        static let uuid = Column(CodingKeys.uuid)
        static let remark = Column(CodingKeys.remark)
        static let speed = Column(CodingKeys.speed)
        static let sort = Column(CodingKeys.sort)
        static let `protocol` = Column(CodingKeys.protocol)
        static let subid = Column(CodingKeys.subid)
        static let address = Column(CodingKeys.address)
        static let port = Column(CodingKeys.port)
        static let password = Column(CodingKeys.password)
        static let alterId = Column(CodingKeys.alterId)
        static let encryption = Column(CodingKeys.encryption)
        static let network = Column(CodingKeys.network)
        static let headerType = Column(CodingKeys.headerType)
        static let host = Column(CodingKeys.host)
        static let path = Column(CodingKeys.path)
        static let security = Column(CodingKeys.security)
        static let allowInsecure = Column(CodingKeys.allowInsecure)
        static let pinnedPeerCertSha256 = Column(CodingKeys.pinnedPeerCertSha256)
        static let flow = Column(CodingKeys.flow)
        static let sni = Column(CodingKeys.sni)
        static let alpn = Column(CodingKeys.alpn)
        static let fingerprint = Column(CodingKeys.fingerprint)
        static let publicKey = Column(CodingKeys.publicKey)
        static let shortId = Column(CodingKeys.shortId)
        static let spiderX = Column(CodingKeys.spiderX)
        static let extra = Column(CodingKeys.extra)
        static let shareUri = Column(CodingKeys.shareUri)
        static let serverIp = Column(CodingKeys.serverIp)
        static let serverRegion = Column(CodingKeys.serverRegion)
        static let downloadSpeed = Column(CodingKeys.downloadSpeed)
        static let coreType = Column(CodingKeys.coreType)
        // 统计
        static let totalUp = Column(CodingKeys.totalUp)
        static let totalDown = Column(CodingKeys.totalDown)
        static let todayUp = Column(CodingKeys.todayUp)
        static let todayDown = Column(CodingKeys.todayDown)
        static let lastUpdate = Column(CodingKeys.lastUpdate)
    }

    // MARK: - Hysteria2 Config
    struct Hysteria2Config: Codable {
        var obfsPassword: String = ""
        var hopPortRange: String = ""
        var hopInterval: Int = 30
        var bandwidthUp: String = ""
        var bandwidthDown: String = ""
        var masqueradeJson: String = ""
        var finalMaskJson: String = ""
    }

    func getHysteria2Config() -> Hysteria2Config {
        guard let data = extra.data(using: .utf8),
              let config = try? JSONDecoder().decode(Hysteria2Config.self, from: data) else {
            return Hysteria2Config()
        }
        return config
    }

    // MARK: - WireGuard Config
    // 地址/端口存对端 endpoint, password 存本地私钥, publicKey 存对端公钥, 其余存在 extra
    struct WireGuardConfig: Codable {
        var localAddress: String = "" // 本地地址, 逗号分隔, 如 172.16.0.2/32,fd01::2/128
        var preSharedKey: String = ""
        var reserved: String = "" // 逗号分隔的 3 个数字, 如 1,2,3
        var mtu: Int = 1280
    }

    func getWireGuardConfig() -> WireGuardConfig {
        guard let data = extra.data(using: .utf8),
              let config = try? JSONDecoder().decode(WireGuardConfig.self, from: data) else {
            return WireGuardConfig()
        }
        return config
    }

    mutating func setWireGuardConfig(_ config: WireGuardConfig) {
        guard let data = try? JSONEncoder().encode(config),
              let jsonString = String(data: data, encoding: .utf8) else { return }
        extra = jsonString
    }

    // 定义迁移
    static func registerMigrations(in migrator: inout DatabaseMigrator) {
        // 创建表
        migrator.registerMigration("createProfileTable") { db in
            try db.create(table: databaseTableName) { t in
                t.column(Columns.uuid.name, .text).notNull().primaryKey()
                t.column(Columns.remark.name, .text).notNull().defaults(to: "")
                t.column(Columns.speed.name, .integer).notNull()
                t.column(Columns.sort.name, .integer).notNull()
                t.column(Columns.protocol.name, .text).notNull()
                t.column(Columns.subid.name, .text)
                t.column(Columns.address.name, .text).notNull()
                t.column(Columns.port.name, .integer).notNull()
                t.column(Columns.password.name, .text)
                t.column(Columns.alterId.name, .integer)
                t.column(Columns.encryption.name, .text)
                t.column(Columns.network.name, .text)
                t.column(Columns.headerType.name, .text)
                t.column(Columns.host.name, .text)
                t.column(Columns.path.name, .text)
                t.column(Columns.security.name, .text)
                t.column(Columns.allowInsecure.name, .boolean)
                t.column(Columns.flow.name, .text)
                t.column(Columns.sni.name, .text)
                t.column(Columns.alpn.name, .text)
                t.column(Columns.fingerprint.name, .text)
                t.column(Columns.publicKey.name, .text)
                t.column(Columns.shortId.name, .text)
                t.column(Columns.spiderX.name, .text)
                t.column(Columns.extra.name, .text)
                t.column(Columns.shareUri.name, .text)
                t.column(Columns.serverIp.name, .text).notNull().defaults(to: "")
                t.column(Columns.serverRegion.name, .text).notNull().defaults(to: "")
                // 统计
                t.column(Columns.totalUp.name, .integer).notNull().defaults(to: 0)
                t.column(Columns.totalDown.name, .integer).notNull().defaults(to: 0)
                t.column(Columns.todayUp.name, .integer).notNull().defaults(to: 0)
                t.column(Columns.todayDown.name, .integer).notNull().defaults(to: 0)
                t.column(Columns.lastUpdate.name, .datetime).defaults(sql: "CURRENT_TIMESTAMP")
            }
        }

        migrator.registerMigration("addProfileCoreType") { db in
            let hasCoreTypeColumn = try db.columns(in: databaseTableName).contains { $0.name == Columns.coreType.name }
            guard !hasCoreTypeColumn else { return }
            try db.alter(table: databaseTableName) { t in
                t.add(column: Columns.coreType.name, .text).defaults(to: ProfileCoreSelection.auto.rawValue)
            }
        }

        migrator.registerMigration("addProfileServerIpAndRegion") { db in
            let cols = Set(try db.columns(in: databaseTableName).map(\.name))
            if !cols.contains(Columns.serverIp.name) {
                try db.alter(table: databaseTableName) { t in
                    t.add(column: Columns.serverIp.name, .text).notNull().defaults(to: "")
                }
            }
            if !cols.contains(Columns.serverRegion.name) {
                try db.alter(table: databaseTableName) { t in
                    t.add(column: Columns.serverRegion.name, .text).notNull().defaults(to: "")
                }
            }
        }

        migrator.registerMigration("addProfilePinnedPeerCertSha256") { db in
            let hasColumn = try db.columns(in: databaseTableName).contains { $0.name == Columns.pinnedPeerCertSha256.name }
            guard !hasColumn else { return }
            try db.alter(table: databaseTableName) { t in
                t.add(column: Columns.pinnedPeerCertSha256.name, .text).notNull().defaults(to: "")
            }
        }
        // 下载测速结果
        migrator.registerMigration("addProfileDownloadSpeed") { db in
            let hasColumn = try db.columns(in: databaseTableName).contains { $0.name == Columns.downloadSpeed.name }
            guard !hasColumn else { return }
            try db.alter(table: databaseTableName) { t in
                t.add(column: Columns.downloadSpeed.name, .integer).notNull().defaults(to: 0)
            }
        }
    }

}

enum CombinationColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, teal, blue, indigo, purple, pink, gray

    var id: Self { self }

    var displayName: String { rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .red:     return .systemRed
        case .orange:  return .systemOrange
        case .yellow:  return .systemYellow
        case .green:   return .systemGreen
        case .teal:    return .systemTeal
        case .blue:    return .systemBlue
        case .indigo:  return .systemIndigo
        case .purple:  return .systemPurple
        case .pink:    return .systemPink
        case .gray:    return .systemGray
        }
    }

    var color: Color {
        Color(nsColor)
    }
}

enum CombinedInboundType: String, Codable, CaseIterable, Identifiable {
    case http
    case socks
    case mixed

    var id: Self { self }

    var v2rayProtocol: V2rayProtocolInbound {
        switch self {
        case .http: return .http
        case .socks: return .socks
        case .mixed: return .mixed
        }
    }
}

/// 组合出站模式: balance=每个分组的多个出站负载均衡, chain=每个分组的出站按顺序串联为链式代理(第一个为入口,最后一个为出口)
enum CombinedOutboundMode: String, Codable, CaseIterable, Identifiable {
    case balance
    case chain

    var id: Self { self }
}

struct CombinedInboundOutboundGroup: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var inboundType: CombinedInboundType = .mixed
    var port: Int = 1080
    var outboundProfileUUIDs: [String] = []
}

/// 组合配置出站 tag: 链式节点使用独立前缀，统计时不把整条链的延迟写回单个节点
func combinedOutboundTag(isChain: Bool, groupIndex: Int, profileIndex: Int, uuid: String) -> String {
    let prefix = isChain ? "combo-chain" : "combo-out"
    return "\(prefix)-\(groupIndex)-\(profileIndex)-\(uuid)"
}

struct CombinedConfigEntity: Codable, Identifiable, Equatable, Hashable, Transferable, TableRecord, FetchableRecord, PersistableRecord, IdColumnProtocol {
    var uuid: String
    var remark: String
    var sort: Int
    var groupsJson: String
    var coreType: ProfileCoreSelection?
    var colorName: String
    var balancerStrategy: String
    var outboundMode: CombinedOutboundMode
    var lastUpdate: Date

    static let draggableType = UTType(exportedAs: "net.yanue.V2rayU")
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: draggableType)
    }

    var id: String { uuid }
    static var idColumn: Column { CombinedConfigEntity.Columns.uuid }
    static var databaseTableName: String { "combined_config" }

    enum CodingKeys: String, CodingKey {
        case uuid, remark, sort, groupsJson, coreType, colorName, balancerStrategy, outboundMode, lastUpdate
    }

    enum Columns {
        static let uuid = Column(CodingKeys.uuid)
        static let remark = Column(CodingKeys.remark)
        static let sort = Column(CodingKeys.sort)
        static let groupsJson = Column(CodingKeys.groupsJson)
        static let coreType = Column(CodingKeys.coreType)
        static let colorName = Column(CodingKeys.colorName)
        static let balancerStrategy = Column(CodingKeys.balancerStrategy)
        static let outboundMode = Column(CodingKeys.outboundMode)
        static let lastUpdate = Column(CodingKeys.lastUpdate)
    }

    init(
        uuid: String = UUID().uuidString,
        remark: String = "",
        sort: Int = 0,
        groups: [CombinedInboundOutboundGroup] = [CombinedInboundOutboundGroup()],
        coreType: ProfileCoreSelection? = .auto,
        colorName: String = CombinationColor.blue.rawValue,
        balancerStrategy: String = "roundRobin",
        outboundMode: CombinedOutboundMode = .balance,
        lastUpdate: Date = Date()
    ) {
        self.uuid = uuid
        self.remark = remark
        self.sort = sort
        self.coreType = coreType
        self.colorName = colorName
        self.balancerStrategy = balancerStrategy
        self.outboundMode = outboundMode
        self.lastUpdate = lastUpdate
        self.groupsJson = CombinedConfigEntity.encodeGroups(groups)
    }

    var groups: [CombinedInboundOutboundGroup] {
        get { CombinedConfigEntity.decodeGroups(groupsJson) }
        set { groupsJson = CombinedConfigEntity.encodeGroups(newValue) }
    }

    var displayName: String {
        remark.isEmpty ? "组合配置" : remark
    }

    /// 分组是否按链式代理生成（至少两个节点，否则等同普通单出站）
    func isChain(_ group: CombinedInboundOutboundGroup) -> Bool {
        outboundMode == .chain && group.outboundProfileUUIDs.count > 1
    }

    func affectedChain(by deleted: Set<String>) -> Bool {
        outboundMode == .chain && groups.contains { !deleted.isDisjoint(with: $0.outboundProfileUUIDs) }
    }

    mutating func removeDeletedProfiles(_ deleted: Set<String>) -> Bool {
        guard outboundMode == .balance else { return false }
        var remaining = groups
        guard remaining.contains(where: { !deleted.isDisjoint(with: $0.outboundProfileUUIDs) }) else { return false }
        for index in remaining.indices {
            remaining[index].outboundProfileUUIDs.removeAll { deleted.contains($0) }
        }
        remaining.removeAll { $0.outboundProfileUUIDs.isEmpty }
        groups = remaining
        return true
    }

    func hasValidGroups(profileUUIDs: Set<String>) -> Bool {
        let currentGroups = groups
        var usedPorts = Set<Int>()
        return !currentGroups.isEmpty && currentGroups.allSatisfy { group in
            let ids = group.outboundProfileUUIDs
            return (1...65535).contains(group.port) && usedPorts.insert(group.port).inserted
                && !ids.isEmpty && (outboundMode != .chain || isChain(group))
                && profileUUIDs.isSuperset(of: ids)
        }
    }

    static func encodeGroups(_ groups: [CombinedInboundOutboundGroup]) -> String {
        guard let data = try? JSONEncoder().encode(groups),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    static func decodeGroups(_ text: String) -> [CombinedInboundOutboundGroup] {
        guard let data = text.data(using: .utf8),
              let groups = try? JSONDecoder().decode([CombinedInboundOutboundGroup].self, from: data) else {
            return []
        }
        return groups
    }

    static func registerMigrations(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createCombinedConfigTable") { db in
            try db.create(table: databaseTableName, ifNotExists: true) { t in
                t.column(Columns.uuid.name, .text).notNull().primaryKey()
                t.column(Columns.remark.name, .text).notNull().defaults(to: "")
                t.column(Columns.sort.name, .integer).notNull().defaults(to: 0)
                t.column(Columns.groupsJson.name, .text).notNull().defaults(to: "[]")
                t.column(Columns.coreType.name, .text).defaults(to: ProfileCoreSelection.auto.rawValue)
                t.column(Columns.lastUpdate.name, .datetime).defaults(sql: "CURRENT_TIMESTAMP")
            }
        }
        migrator.registerMigration("addColorAndBalancerToCombinedConfig") { db in
            if try !db.tableExists(databaseTableName) { return }
            if try !db.columns(in: databaseTableName).contains(where: { $0.name == "colorName" }) {
                try db.alter(table: databaseTableName) { t in
                    t.add(column: Columns.colorName.name, .text).defaults(to: CombinationColor.blue.rawValue)
                }
            }
            if try !db.columns(in: databaseTableName).contains(where: { $0.name == "balancerStrategy" }) {
                try db.alter(table: databaseTableName) { t in
                    t.add(column: Columns.balancerStrategy.name, .text).defaults(to: "roundRobin")
                }
            }
        }
        migrator.registerMigration("addOutboundModeToCombinedConfig") { db in
            if try !db.tableExists(databaseTableName) { return }
            if try !db.columns(in: databaseTableName).contains(where: { $0.name == "outboundMode" }) {
                try db.alter(table: databaseTableName) { t in
                    t.add(column: Columns.outboundMode.name, .text).notNull().defaults(to: CombinedOutboundMode.balance.rawValue)
                }
            }
        }
    }
}

extension CombinedConfigEntity {
    mutating func trimFields() {
        remark = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        balancerStrategy = balancerStrategy.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct CombinedConfigStore: StoreProtocol {
    typealias Entity = CombinedConfigEntity

    static let shared = CombinedConfigStore()

    let dbReader: DatabaseReader = AppDatabase.shared.reader
    let dbWriter: DatabaseWriter = AppDatabase.shared.dbWriter

    @discardableResult
    func upsert(_ entity: Entity) -> Bool {
        var trimmed = entity
        trimmed.trimFields()
        do {
            try dbWriter.write { db in
                try trimmed.save(db)
            }
            return true
        } catch {
            logger.error("CombinedConfigStore.upsert error: \(error)")
            return false
        }
    }

    @discardableResult
    func insert(_ entity: Entity) -> Bool {
        var trimmed = entity
        trimmed.trimFields()
        do {
            try dbWriter.write { db in
                try trimmed.insert(db)
            }
            return true
        } catch {
            logger.error("CombinedConfigStore.insert error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateSortOrder(_ entities: [CombinedConfigEntity]) -> Bool {
        do {
            try dbWriter.write { db in
                for (index, var entity) in entities.enumerated() {
                    entity.sort = index
                    entity.lastUpdate = Date()
                    try entity.update(db, columns: [CombinedConfigEntity.Columns.sort, CombinedConfigEntity.Columns.lastUpdate])
                }
            }
            return true
        } catch {
            logger.error("CombinedConfigStore.updateSortOrder error: \(error)")
            return false
        }
    }

    /// 当 outbound profile 被删除时，从所有组合配置中移除该 UUID
    /// 如果某个 group 变空则移除该 group，如果所有 group 都空了则删除整个组合
    @MainActor static func removeProfile(uuid: String) {
        removeProfiles(uuids: [uuid])
    }

    /// 批量版本: 一次遍历处理所有被删除的 profile, 只刷新一次菜单
    @MainActor static func removeProfiles(uuids: Set<String>) {
        guard !uuids.isEmpty else { return }
        let store = CombinedConfigStore.shared
        for var combo in store.fetchAll() {
            guard combo.removeDeletedProfiles(uuids) else { continue }
            if combo.groups.isEmpty {
                store.delete(uuid: combo.uuid)
                if AppState.shared.runningCombination == combo.uuid {
                    AppState.shared.runningCombination = ""
                }
            } else {
                combo.lastUpdate = Date()
                store.upsert(combo)
            }
        }
        // 组合和服务器共用一个菜单, 这里会顺带刷新服务器菜单(此时被删的 profile 已不在库里)
        AppMenuManager.shared.refreshCombinedConfigItems()
    }

    func getValidCombination(uuid: String) -> CombinedConfigEntity? {
        guard let item = fetchOne(uuid: uuid) else { return nil }
        let profileUUIDs = Set(ProfileStore.shared.fetchAll().map(\.uuid))
        return item.hasValidGroups(profileUUIDs: profileUUIDs) ? item : nil
    }
}
