//
//  SingBoxConfig.swift
//  V2rayU
//
//  Created by yanue on 2026/1/7.
//

import Foundation

// 顶层 sing-box 配置结构
struct SingboxStruct: Codable {
    var log: LogConfig = LogConfig(level: "info")
    var inbounds: [SingboxInbound] = []
    var outbounds: [SingboxOutbound] = []
    var endpoints: [SingboxEndpoint]? = nil // sing-box >= 1.11: WireGuard 只能作为 endpoint
    var dns: DNSConfig = DNSConfig()
    var route: RouteConfig = RouteConfig()
    var experimental: ExperimentalConfig? = nil   // 新增字段

    func toJSON(version: SingboxVersion = SingboxVersion(getSingboxVersion()) ?? SingboxVersion(1, 13, 0)) -> String {
        var config = self
        if version >= SingboxVersion(1, 14, 0) {
            config.dns.independent_cache = nil
        }
        if version >= SingboxVersion(1, 11, 0) {
            config.moveWireGuardToEndpoints()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let jsonData = try? encoder.encode(config),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            return "{}"
        }
        return jsonString
    }
}

// 顶层 experimental 改成 clash_api
struct ExperimentalConfig: Codable {
    var clash_api: ClashAPIConfig? = nil
    var cache_file: CacheFileConfig? = nil
}

struct CacheFileConfig: Codable {
    var enabled: Bool
}

// Clash API 配置
struct ClashAPIConfig: Codable {
    var external_controller: String   // API监听地址，例如 "127.0.0.1:9090"
    var secret: String?              // 可选，访问API的密钥
}

// 日志配置
struct LogConfig: Codable {
    var disabled: Bool? = nil
    var level: String
    var output: String?
    var timestamp: Bool? = true

    init(
        disabled: Bool? = nil,
        level: String,
        output: String? = nil,
        timestamp: Bool? = true
    ) {
        self.disabled = disabled
        self.level = level
        self.output = output
        self.timestamp = timestamp
    }
}

// Inbound
struct SingboxInbound: Codable {
    var type: String
    var tag: String?
    var listen: String?
    var listen_port: Int?
    var address: [String]?
    var auto_route: Bool?
    var strict_route: Bool?
    var route_exclude_address: [String]?
    var mtu: Int?
    var stack: String?  // 对 tun 需要: system
    var sniff: Bool? // 对 tun 需要
    var sniff_override_destination: Bool? // 对 tun 需要, 很重要, 不然需要手动在设置界面上设置dns
    var dns_mode: String? // sing-box >= 1.14.0: "disabled"|"native"|"hijack"
}

// Outbound
struct SingboxOutbound: Codable {
    var type: String
    var tag: String?
    var server: String?
    var server_port: Int?
    var password: String? // trojan, hysteria2
    var method: String? // 仅ss
    var uuid: String? // vmess|vless
    var security: String? // vmess
    var alter_id: Int? // vmess
    var global_padding: Bool? // vmess
    var authenticated_length: Bool? // vmess
    var flow: String? // 新增支持 vless flow
    var username: String? // socks5|http
    var domain_resolver: String?
    var multiplex: SingboxMultiplexConfig?
    var tls: TLSConfig?
    var transport: TransportConfig?
    // hysteria2
    var up_mbps: Int?
    var down_mbps: Int?
    var obfs: Hysteria2ObfsConfig?
    var hop_interval: String?
    var outbounds: [String]?
    var `default`: String?
    var detour: String? // 经由指定 tag 的出站拨号(链式代理)
    var congestion_control: String? // tuic
    var udp_relay_mode: String? // tuic
    // wireguard (旧版 outbound 写法, sing-box >= 1.11 转成 endpoint)
    var local_address: [String]?
    var private_key: String?
    var peer_public_key: String?
    var pre_shared_key: String?
    var reserved: [Int]?
    var mtu: Int?

    init(
        type: String,
        tag: String? = nil,
        server: String? = nil,
        server_port: Int? = nil,
        password: String? = nil,
        method: String? = nil,
        uuid: String? = nil,
        security: String? = nil,
        alter_id: Int? = nil,
        global_padding: Bool? = nil,
        authenticated_length: Bool? = nil,
        flow: String? = nil,
        username: String? = nil,
        domain_resolver: String? = nil,
        multiplex: SingboxMultiplexConfig? = nil,
        tls: TLSConfig? = nil,
        transport: TransportConfig? = nil,
        up_mbps: Int? = nil,
        down_mbps: Int? = nil,
        obfs: Hysteria2ObfsConfig? = nil,
        hop_interval: String? = nil,
        outbounds: [String]? = nil,
        default: String? = nil
    ) {
        self.type = type
        self.tag = tag
        self.server = server
        self.server_port = server_port
        self.password = password
        self.method = method
        self.uuid = uuid
        self.security = security
        self.alter_id = alter_id
        self.global_padding = global_padding
        self.authenticated_length = authenticated_length
        self.flow = flow
        self.username = username
        self.domain_resolver = domain_resolver
        self.multiplex = multiplex
        self.tls = tls
        self.transport = transport
        self.up_mbps = up_mbps
        self.down_mbps = down_mbps
        self.obfs = obfs
        self.hop_interval = hop_interval
        self.outbounds = outbounds
        self.`default` = `default`
    }
}

// WireGuard endpoint (sing-box >= 1.11)
struct SingboxEndpoint: Codable {
    var type: String = "wireguard"
    var tag: String?
    var address: [String]?
    var private_key: String?
    var mtu: Int?
    var peers: [SingboxWireGuardPeer]?
    var detour: String?
    var domain_resolver: String?
}

struct SingboxWireGuardPeer: Codable {
    var address: String?
    var port: Int?
    var public_key: String?
    var pre_shared_key: String?
    var allowed_ips: [String]?
    var reserved: [Int]?
}

extension SingboxStruct {
    /// 旧版 wireguard outbound 在 1.11 废弃、1.13 删除, 改写成 endpoint。
    /// endpoint 不在 outbounds 里, 原来排第一(默认出站)时要显式设 route.final, 否则默认走 direct
    mutating func moveWireGuardToEndpoints() {
        guard outbounds.contains(where: { $0.type == "wireguard" }) else { return }
        if route.final == nil, let first = outbounds.first, first.type == "wireguard" {
            route.final = first.tag
        }
        var converted: [SingboxEndpoint] = endpoints ?? []
        for outbound in outbounds where outbound.type == "wireguard" {
            converted.append(SingboxEndpoint(
                tag: outbound.tag,
                address: outbound.local_address,
                private_key: outbound.private_key,
                mtu: outbound.mtu,
                peers: [SingboxWireGuardPeer(
                    address: outbound.server,
                    port: outbound.server_port,
                    public_key: outbound.peer_public_key,
                    pre_shared_key: outbound.pre_shared_key,
                    allowed_ips: ["0.0.0.0/0", "::/0"],
                    reserved: outbound.reserved
                )],
                detour: outbound.detour,
                domain_resolver: outbound.domain_resolver
            ))
        }
        outbounds.removeAll { $0.type == "wireguard" }
        endpoints = converted
    }
}

struct Hysteria2ObfsConfig: Codable {
    var type: String
    var password: String?
}

struct SingboxMultiplexConfig: Codable {
    var enabled: Bool
    var `protocol`: String?
    var max_connections: Int?
    var min_streams: Int?
    var max_streams: Int?
    var padding: Bool?

    init(
        enabled: Bool,
        protocol: String? = nil,
        max_connections: Int? = nil,
        min_streams: Int? = nil,
        max_streams: Int? = nil,
        padding: Bool? = nil
    ) {
        self.enabled = enabled
        self.`protocol` = `protocol`
        self.max_connections = max_connections
        self.min_streams = min_streams
        self.max_streams = max_streams
        self.padding = padding
    }
}

// Transport 配置
struct TransportConfig: Codable {
    var type: String?              // "tcp", "ws", "grpc", "http"
    var path: String?              // ws/http 路径
    var host: [String]?            // http host (host 数组)
    var headers: [String:String]?  // ws 头部
    var service_name: String?      // grpc service_name
}

// TLS
struct TLSConfig: Codable {
    var enabled: Bool
    var server_name: String?
    var insecure: Bool?
    var alpn: [String]?
    var utls: UTLSConfig?
    var reality: RealityConfig?   // 新增
}

struct RealityConfig: Codable {
    var enabled: Bool
    var public_key: String
    var short_id: String?
    var spider_x: String?
}

struct UTLSConfig: Codable {
    var enabled: Bool
    var fingerprint: String?
}

// DNS
struct DNSConfig: Codable {
    var servers: [DNSServer] = []
    var rules: [DNSRule] = []
    var final: String?
    var independent_cache: Bool?
    var strategy: String?

    init(servers: [DNSServer] = [], rules: [DNSRule] = [], final: String? = nil, independent_cache: Bool? = nil, strategy: String? = nil) {
        self.servers = servers
        self.rules = rules
        self.final = final
        self.independent_cache = independent_cache
        self.strategy = strategy
    }
}

struct DNSRule: Codable {
    var server: String?
    var domain: [String]?
    var domain_suffix: [String]?
    var rule_set: [String]?
    var disable_cache: Bool?
    var action: String?
    var rcode: String?
    var query_type: [Int]?
    var ip_accept_any: Bool?
    var geosite: [String]?
    var geoip: [String]?
    var clash_mode: String?
    var strategy: String?

    init(
        server: String? = nil,
        domain: [String]? = nil,
        domain_suffix: [String]? = nil,
        rule_set: [String]? = nil,
        disable_cache: Bool? = nil,
        action: String? = nil,
        rcode: String? = nil,
        query_type: [Int]? = nil,
        ip_accept_any: Bool? = nil,
        geosite: [String]? = nil,
        geoip: [String]? = nil,
        clash_mode: String? = nil,
        strategy: String? = nil
    ) {
        self.server = server
        self.domain = domain
        self.domain_suffix = domain_suffix
        self.rule_set = rule_set
        self.disable_cache = disable_cache
        self.action = action
        self.rcode = rcode
        self.query_type = query_type
        self.ip_accept_any = ip_accept_any
        self.geosite = geosite
        self.geoip = geoip
        self.clash_mode = clash_mode
        self.strategy = strategy
    }
}

struct DNSServer: Codable {
    var tag: String?
    var type: String?
    var server: String?
    var server_port: Int?
    var domain_resolver: String?
    var path: String?
    var detour: String?
    var predefined: [String: [String]]?
    var inet4_range: String?
    var inet6_range: String?
    var address: String?
    var address_resolver: String?
    var interface: String?

    init(
        tag: String? = nil,
        type: String? = nil,
        server: String? = nil,
        domain_resolver: String? = nil,
        path: String? = nil,
        detour: String? = nil,
        predefined: [String: [String]]? = nil,
        inet4_range: String? = nil,
        inet6_range: String? = nil,
        address: String? = nil,
        address_resolver: String? = nil,
        interface: String? = nil
    ) {
        self.tag = tag
        self.type = type
        self.server = server
        self.domain_resolver = domain_resolver
        self.path = path
        self.detour = detour
        self.predefined = predefined
        self.inet4_range = inet4_range
        self.inet6_range = inet6_range
        self.address = address
        self.address_resolver = address_resolver
        self.interface = interface
    }
}

// TUN stack type
enum TunStack: String, Codable, CaseIterable {
    case system
    case gvisor
    case mixed
}

enum TunDefaultOutbound: String, CaseIterable {
    case proxy
    case direct
}

/// TUN 国内 DNS 的来源: 手动写死地址, 或跟随当前网络 DHCP 下发的 DNS (漫游/内网环境需要)。
enum TunChinaDnsMode: String, CaseIterable {
    case manual
    case dhcp
}

// Route
struct RouteConfig: Codable {
    var auto_detect_interface: Bool = true
    /// 查连接所属进程, 连接面板按进程显示要用; 只在主核心配置里打开 (测延迟等临时配置不需要, 每个连接都查有开销)。
    /// TUN 的 process_name 规则 sing-box 会自己开启查找, 不靠这个
    var find_process: Bool? = nil
    var default_domain_resolver: String = "direct-dns"
    var rules: [RouteRule] = []
    var rule_set: [RuleSetConfig]? = nil
    var final: String? = nil
}

struct RuleSetConfig: Codable {
    var type: String
    var tag: String
    var format: String
    var path: String
}

struct RouteRule: Codable {
    var outbound: String?
    var action: String?
    var domain: [String]?
    var domain_suffix: [String]?
    var domain_keyword: [String]?
    var domain_regex: [String]?
    var geosite: [String]?
    var geoip: [String]?
    var ip_cidr: [String]?
    var ip_is_private: Bool?
    var rule_set: [String]?
    var invert: Bool?
    var process_name: [String]?
    var process_path_regex: [String]?
    var inbound: [String]?
    var network: [String]?
    var port: [Int]?
    var `protocol`: [String]?
    var clash_mode: String?

    init(
        outbound: String? = nil,
        action: String? = nil,
        domain: [String]? = nil,
        domain_suffix: [String]? = nil,
        domain_keyword: [String]? = nil,
        domain_regex: [String]? = nil,
        geosite: [String]? = nil,
        geoip: [String]? = nil,
        ip_cidr: [String]? = nil,
        ip_is_private: Bool? = nil,
        rule_set: [String]? = nil,
        invert: Bool? = nil,
        process_name: [String]? = nil,
        process_path_regex: [String]? = nil,
        inbound: [String]? = nil,
        network: [String]? = nil,
        port: [Int]? = nil,
        `protocol`: [String]? = nil,
        clash_mode: String? = nil
    ) {
        self.outbound = outbound
        self.action = action
        self.domain = domain
        self.domain_suffix = domain_suffix
        self.domain_keyword = domain_keyword
        self.domain_regex = domain_regex
        self.geosite = geosite
        self.geoip = geoip
        self.ip_cidr = ip_cidr
        self.ip_is_private = ip_is_private
        self.rule_set = rule_set
        self.invert = invert
        self.process_name = process_name
        self.process_path_regex = process_path_regex
        self.inbound = inbound
        self.network = network
        self.port = port
        self.`protocol` = `protocol`
        self.clash_mode = clash_mode
    }
}


enum SingboxBundledRuleSet {
    private static let geositeTags: [String: String] = [
        "category-ads-all": "geosite-category-ads-all",
        "cn": "geosite-cn",
        "geolocation-!cn": "geosite-geolocation-!cn",
    ]

    private static let geoipTags: [String: String] = [
        "cn": "geoip-cn",
    ]

    private static let bundledTags = Set(geositeTags.values).union(geoipTags.values)

    static func normalize(routeRules rules: [RouteRule], forceAll: Bool = false) -> (rules: [RouteRule], ruleSets: [RuleSetConfig]) {
        var usedTags: Set<String> = []
        let normalized = rules.map { rule in
            normalize(routeRule: rule, forceAll: forceAll, usedTags: &usedTags)
        }
        return (normalized, ruleSets(for: usedTags))
    }

    static func normalize(dnsRules rules: [DNSRule], forceAll: Bool = false) -> (rules: [DNSRule], ruleSets: [RuleSetConfig]) {
        var usedTags: Set<String> = []
        let normalized = rules.map { rule in
            normalize(dnsRule: rule, forceAll: forceAll, usedTags: &usedTags)
        }
        return (normalized, ruleSets(for: usedTags))
    }

    static func mergeRuleSets(_ groups: [RuleSetConfig]...) -> [RuleSetConfig]? {
        var seen: Set<String> = []
        var merged: [RuleSetConfig] = []
        for group in groups {
            for item in group where !seen.contains(item.tag) {
                seen.insert(item.tag)
                merged.append(item)
            }
        }
        return merged.isEmpty ? nil : merged
    }

    private static func normalize(routeRule rule: RouteRule, forceAll: Bool, usedTags: inout Set<String>) -> RouteRule {
        var rule = rule
        let geositeResult = consume(values: rule.geosite, table: geositeTags, defaultPrefix: "geosite", forceAll: forceAll, usedTags: &usedTags)
        let geoipResult = consume(values: rule.geoip, table: geoipTags, defaultPrefix: "geoip", forceAll: forceAll, usedTags: &usedTags)
        let ruleSet = registerBundled(rule.rule_set, usedTags: &usedTags) + geositeResult.tags + geoipResult.tags

        rule.geosite = geositeResult.remaining.isEmpty ? nil : geositeResult.remaining
        rule.geoip = geoipResult.remaining.isEmpty ? nil : geoipResult.remaining
        rule.rule_set = ruleSet.isEmpty ? nil : ruleSet
        return rule
    }

    private static func normalize(dnsRule rule: DNSRule, forceAll: Bool, usedTags: inout Set<String>) -> DNSRule {
        var rule = rule
        let geositeResult = consume(values: rule.geosite, table: geositeTags, defaultPrefix: "geosite", forceAll: forceAll, usedTags: &usedTags)
        let geoipResult = consume(values: rule.geoip, table: geoipTags, defaultPrefix: "geoip", forceAll: forceAll, usedTags: &usedTags)
        let ruleSet = registerBundled(rule.rule_set, usedTags: &usedTags) + geositeResult.tags + geoipResult.tags

        rule.geosite = geositeResult.remaining.isEmpty ? nil : geositeResult.remaining
        rule.geoip = geoipResult.remaining.isEmpty ? nil : geoipResult.remaining
        rule.rule_set = ruleSet.isEmpty ? nil : ruleSet
        return rule
    }

    /// 规则里直接写的 rule_set 引用 (如兜底的 geoip-cn) 也要登记, 否则没有定义, sing-box 启动即 FATAL (#1708)
    private static func registerBundled(_ ruleSet: [String]?, usedTags: inout Set<String>) -> [String] {
        let tags = ruleSet ?? []
        for tag in tags where bundledTags.contains(tag) {
            usedTags.insert(tag)
        }
        return tags
    }

    private static func consume(values: [String]?, table: [String: String], defaultPrefix: String, forceAll: Bool, usedTags: inout Set<String>) -> (tags: [String], remaining: [String]) {
        guard let values else { return ([], []) }
        var tags: [String] = []
        var remaining: [String] = []
        for value in values {
            if let tag = table[value] {
                tags.append(tag)
                usedTags.insert(tag)
            } else if !forceAll {
                // keep unrecognized geosite/geoip for older sing-box versions
                remaining.append(value)
            }
            // forceAll: unrecognized values are dropped entirely
            // (no geosite/geoip support + no .srs file to back rule_set)
        }
        return (tags, remaining)
    }

    private static func ruleSets(for tags: Set<String>) -> [RuleSetConfig] {
        tags.sorted().map { tag in
            RuleSetConfig(
                type: "local",
                tag: tag,
                format: "binary",
                path: RuleSetLocator.singboxRuleSetFile(tag: tag)
            )
        }
    }
}

extension SingboxStruct {
    mutating func applyBundledRuleSets() {
        guard SingboxVersionCheck.supportsRuleSet() else { return }
        let forceAll = SingboxVersionCheck.geositeRemoved()

        let normalizedRoute = SingboxBundledRuleSet.normalize(routeRules: self.route.rules, forceAll: forceAll)
        let normalizedDns = SingboxBundledRuleSet.normalize(dnsRules: self.dns.rules, forceAll: forceAll)
        self.route.rules = normalizedRoute.rules
        self.dns.rules = normalizedDns.rules
        self.route.rule_set = SingboxBundledRuleSet.mergeRuleSets(normalizedRoute.ruleSets, normalizedDns.ruleSets)
    }
}
