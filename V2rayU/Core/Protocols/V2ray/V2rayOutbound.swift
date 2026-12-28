 //
//  V2rayOutbound.swift
//  V2rayU
//
//  Created by yanue on 2018/10/26.
//  Copyright © 2018 yanue. All rights reserved.
//

import Foundation

protocol V2rayOutboundSettings: Codable {}

private let modernOutboundKey = CodingUserInfoKey(rawValue: "xray.modernOutbound")!

func xrayConfigEncoder(version: XrayVersion?) -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    encoder.userInfo[modernOutboundKey] = version.map { $0 >= XrayVersion(26, 12, 22) } ?? false
    return encoder
}

private struct FlatServer<User: Encodable>: Encodable {
    let address: String
    let port: Int
    let user: User?

    enum CodingKeys: String, CodingKey { case address, port }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(address, forKey: .address)
        try container.encode(port, forKey: .port)
        try user?.encode(to: encoder)
    }
}

// MARK: - Protocol Definitions
enum V2rayProtocolOutbound: String, Codable, CaseIterable, Identifiable {
    case trojan, vmess, vless, shadowsocks, socks, dns, http, blackhole, freedom, anytls, naive, tuic, wireguard
    case hysteria2 = "hysteria"
    var id: Self { self }
    
    func showInEditor () -> Bool {
        switch self {
        case .socks, .dns, .http, .blackhole, .freedom:
            return false
        default:
            return true
        }
    }
}

// MARK: - V2rayOutbound Definition
final class V2rayOutbound: Codable {
    var sendThrough: String?
    var `protocol`: V2rayProtocolOutbound = .freedom
    var tag: String?
    var streamSettings: V2rayStreamSettings?
    var proxySettings: ProxySettings?
    var mux: V2rayOutboundMux?
    var settings: V2rayOutboundSettings?

    enum CodingKeys: String, CodingKey {
        case sendThrough, `protocol`, tag, streamSettings, proxySettings, mux, settings
    }
    
    // 空 init 初始化器
    init() {}
    
    // MARK: - Decoding
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        sendThrough = try? container.decode(String.self, forKey: .sendThrough)
        `protocol` = try container.decode(V2rayProtocolOutbound.self, forKey: .`protocol`)
        tag = try? container.decode(String.self, forKey: .tag)
        streamSettings = try? container.decode(V2rayStreamSettings.self, forKey: .streamSettings)
        proxySettings = try? container.decode(ProxySettings.self, forKey: .proxySettings)
        mux = try? container.decode(V2rayOutboundMux.self, forKey: .mux)

        // Dynamically decode settings based on protocol
        switch `protocol` {
        case .blackhole: settings = try? container.decode(V2rayOutboundBlackhole.self, forKey: .settings)
        case .freedom: settings = try? container.decode(V2rayOutboundFreedom.self, forKey: .settings)
        case .shadowsocks: settings = try? container.decode(V2rayOutboundShadowsocks.self, forKey: .settings)
        case .socks: settings = try? container.decode(V2rayOutboundSocks.self, forKey: .settings)
        case .vmess: settings = try? container.decode(V2rayOutboundVMess.self, forKey: .settings)
        case .dns: settings = try? container.decode(V2rayOutboundDns.self, forKey: .settings)
        case .http: settings = try? container.decode(V2rayOutboundHttp.self, forKey: .settings)
        case .vless: settings = try? container.decode(V2rayOutboundVLess.self, forKey: .settings)
        case .trojan: settings = try? container.decode(V2rayOutboundTrojan.self, forKey: .settings)
        case .hysteria2: settings = try? container.decode(V2rayOutboundHysteria2.self, forKey: .settings)
        case .wireguard: settings = try? container.decode(V2rayOutboundWireGuard.self, forKey: .settings)
        case .anytls, .naive, .tuic: settings = nil
        }
    }

    // MARK: - Encoding
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encodeIfPresent(sendThrough, forKey: .sendThrough)
        let modern = encoder.userInfo[modernOutboundKey] as? Bool == true
        let block = modern && `protocol` == .blackhole
        try container.encode(block ? V2rayProtocolOutbound.freedom : `protocol`, forKey: .`protocol`)
        try container.encodeIfPresent(tag, forKey: .tag)
        try container.encodeIfPresent(streamSettings, forKey: .streamSettings)
        try container.encodeIfPresent(proxySettings, forKey: .proxySettings)
        try container.encodeIfPresent(mux, forKey: .mux)

        if block {
            let reply = (settings as? V2rayOutboundBlackhole)?.response.type ?? "none"
            try container.encode(BlockSettings(firewall: [.init(reply: .init(type: reply))]), forKey: .settings)
            return
        }
        if modern, let flat = flatSettings {
            try container.encode(flat, forKey: .settings)
            return
        }

        // Dynamically encode settings based on protocol
        switch settings {
        case let value as V2rayOutboundBlackhole: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundFreedom: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundShadowsocks: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundSocks: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundVMess: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundDns: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundHttp: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundVLess: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundTrojan: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundHysteria2: try container.encode(value, forKey: .settings)
        case let value as V2rayOutboundWireGuard: try container.encode(value, forKey: .settings)
        default: break
        }
    }
}

extension V2rayOutbound {
    private var flatSettings: (any Encodable)? {
        switch settings {
        case let value as V2rayOutboundVMess:
            return value.vnext.first.map { FlatServer(address: $0.address, port: $0.port, user: $0.users.first) }
        case let value as V2rayOutboundVLess:
            return value.vnext.first.map { FlatServer(address: $0.address, port: $0.port, user: $0.users.first) }
        case let value as V2rayOutboundSocks:
            return value.servers.first.map { FlatServer(address: $0.address, port: $0.port, user: $0.users?.first) }
        case let value as V2rayOutboundHttp:
            return value.servers.first.map { FlatServer(address: $0.address, port: $0.port, user: $0.users.first) }
        case let value as V2rayOutboundTrojan: return value.servers.first
        case let value as V2rayOutboundShadowsocks: return value.servers.first
        default: return nil
        }
    }

    func toJSON(version: XrayVersion? = XrayCompatibilityResolver.currentVersion()) -> String {
        let encoder = xrayConfigEncoder(version: version)
        guard let jsonData = try? encoder.encode(self),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            return "{}"
        }
        return jsonString
    }
}

struct V2rayOutboundMux: Codable {
    var enabled: Bool = false
    var concurrency: Int = 8
    var xudpConcurrency: Int?
    var xudpProxyUDP443: Bool? // 控制 Mux 对于被代理的 UDP/443（QUIC）流量的处理方式: reject-默认,allow-允许,skip-跳过
}

// protocol
// Blackhole
struct V2rayOutboundBlackhole: V2rayOutboundSettings {
    var response: V2rayOutboundBlackholeResponse = V2rayOutboundBlackholeResponse()
}

struct V2rayOutboundBlackholeResponse: Codable {
    var type: String = "http" // none | http - Blackhole 会发回一个简单的 HTTP 403 数据包，然后关闭连接。
}

private struct BlockSettings: Encodable {
    struct Rule: Encodable {
        let action = "block"
        let delay = 0
        let logLevel = "none"
        let reply: V2rayOutboundBlackholeResponse
    }
    let firewall: [Rule]
}

// Freedom
struct V2rayOutboundFreedom: V2rayOutboundSettings {
    var domainStrategy: String? = "AsIs" // UseIP | AsIs
}

struct V2rayOutboundShadowsocks: V2rayOutboundSettings {
    var servers: [V2rayOutboundShadowsockServer] = [V2rayOutboundShadowsockServer()]
}

let V2rayOutboundShadowsockMethod = ["2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305", "aes-256-gcm", "aes-128-gcm", "chacha20-poly1305", "chacha20-ietf-poly1305", "xchacha20-poly1305", "xchacha20-ietf-poly1305", "none", "plain"]

struct V2rayOutboundShadowsockServer: Codable {
    var address: String = ""
    var port: Int = 0
    var method: String = "aes-256-gcm"
    var password: String = ""
    var uot: Bool = false // 必填。是否启用udp over tcp。
    var UoTVersion: Int = 2 // UDP over TCP 的实现版本。
    var email: String? // 选填
    var level: Int? // 选填,默认 0
}

struct V2rayOutboundSocks: V2rayOutboundSettings {
    var servers: [V2rayOutboundSockServer] = [V2rayOutboundSockServer()]
}

struct V2rayOutboundSockServer: Codable {
    var address: String = ""
    var port: Int = 0
    var users: [V2rayOutboundSockUser]?
}

struct V2rayOutboundSockUser: Codable {
    var user: String = ""
    var pass: String = ""
    var level: Int = 0
}

// VMess 依赖于系统时间，请确保使用 Xray 的系统 UTC 时间误差在 120 秒之内，时区无关。
struct V2rayOutboundVMess: V2rayOutboundSettings {
    var vnext: [V2rayOutboundVMessItem] = [V2rayOutboundVMessItem()]
}

struct V2rayOutboundVMessItem: Codable {
    var address: String = ""
    var port: Int = 443
    var users: [V2rayOutboundVMessUser] = [V2rayOutboundVMessUser()]
}

let V2rayOutboundVMessSecurity = ["aes-128-gcm", "chacha20-poly1305", "auto", "none"]

struct V2rayOutboundVMessUser: Codable {
    var id: String = ""
    var alterId: Int = 64// 0-65535
    var security: String = "auto" // aes-128-gcm/chacha20-poly1305/auto/none
}

struct V2rayOutboundDns: V2rayOutboundSettings {
    var network: String? // "tcp" | "udp" | ""
    var address: String? // dns地址如: 1.1.1.1
    var port: Int?
    var nonIPQuery: String? // drop | skip
    var blockTypes: [Int]? // 如 "blockTypes":[65,28] 表示屏蔽type 65(HTTPS) 和 28(AAAA)
}

struct V2rayOutboundHttp: V2rayOutboundSettings {
    var servers: [V2rayOutboundHttpServer] = [V2rayOutboundHttpServer()]
}

struct V2rayOutboundHttpServer: Codable {
    var address: String = ""
    var port: Int = 0
    var users: [V2rayOutboundHttpUser] = [V2rayOutboundHttpUser()]
}

struct V2rayOutboundHttpUser: Codable {
    var user: String = ""
    var pass: String = ""
}

// WireGuard: https://xtls.github.io/config/outbounds/wireguard.html
struct V2rayOutboundWireGuard: V2rayOutboundSettings {
    var secretKey: String = ""
    var address: [String] = []
    var peers: [V2rayOutboundWireGuardPeer] = []
    var mtu: Int?
    var reserved: [Int]?
}

struct V2rayOutboundWireGuardPeer: Codable {
    var publicKey: String = ""
    var preSharedKey: String?
    var endpoint: String = "" // host:port, IPv6 需加 []
    var allowedIPs: [String]?
}

struct V2rayOutboundVLess: V2rayOutboundSettings {
    var vnext: [V2rayOutboundVLessItem] = [V2rayOutboundVLessItem()]
}

struct V2rayOutboundVLessItem: Codable {
    var address: String = ""
    var port: Int = 443
    var users: [V2rayOutboundVLessUser] = [V2rayOutboundVLessUser()]
}

struct V2rayOutboundVLessUser: Codable {
    var id: String = ""
    // 流控模式，用于选择 XTLS 的算法。
    // 目前出站协议中有以下流控模式可选：
    // 无 flow 或者 空字符： 使用普通 TLS 代理
    // xtls-rprx-vision：使用新 XTLS 模式 包含内层握手随机填充 支持 uTLS 模拟客户端指纹
    // xtls-rprx-vision-udp443：同 xtls-rprx-vision, 但是不会拦截目标为 443 端口的 UDP 流量
    // 此外，目前 XTLS 仅支持 TCP+TLS/Reality。
    var flow: String = ""
    var encryption: String = "none" // 必填,不能为空字符串,默认 none; 非 none 为 VLESS Encryption(Xray-core >= 25.8.31)
    var level: Int? // 选填,默认 0
}

struct V2rayOutboundTrojan: V2rayOutboundSettings {
    var servers: [V2rayOutboundTrojanServer] = [V2rayOutboundTrojanServer()]
}

struct V2rayOutboundTrojanServer: Codable {
    var address: String = ""
    var port: Int = 0
    var password: String = ""
    var email: String? // 选填
    var level: Int? // 选填,默认 0
}

// Hysteria2 (protocol name is "hysteria" with version 2 in Xray-core)
struct V2rayOutboundHysteria2: V2rayOutboundSettings {
    var version: Int = 2
    var address: String = ""
    var port: Int = 0
}
