import Foundation
import Testing
@testable import V2rayU

struct CoreVersionMigrationTests {
    @Test func automaticAndForcedSelection() {
        var profile = ProfileEntity(protocol: .vless, address: "public.example.com", port: 443, password: "uuid")
        V2rayOutboundHandler.$testCoreVersionOverride.withValue(XrayVersion(26, 6, 27)) {
            #expect(profile.resolveCoreCompatibility().coreType == .XrayCore)
        }
        V2rayOutboundHandler.$testCoreVersionOverride.withValue(XrayVersion(26, 12, 22)) {
            let blocked = profile.resolveCoreCompatibility()
            #expect(!blocked.canLaunch && blocked.warningMessage != nil)
            profile.coreType = .xray
            #expect(!profile.resolveCoreCompatibility().canLaunch)
            profile.coreType = .auto
            profile.network = .xhttp
            #expect(!profile.resolveCoreCompatibility().canLaunch)
            profile.network = .tcp
            profile.security = .tls
            let fallback = profile.resolveCoreCompatibility()
            #expect(fallback.coreType == .SingBox && fallback.canLaunch)
            profile.allowInsecure = false
            let secure = profile.resolveCoreCompatibility()
            #expect(secure.coreType == .XrayCore && secure.canLaunch)
        }
    }

    @Test func combinationChecksEveryHopAgainstSelectedCore() {
        V2rayOutboundHandler.$testCoreVersionOverride.withValue(XrayVersion(26, 12, 22)) {
            let encrypted = ProfileEntity(protocol: .vless, address: "server.example.com", port: 443, password: "uuid", encryption: "mlkem768x25519plus.native.0rtt.Key", coreType: .xray)
            let second = ProfileEntity(protocol: .socks, address: "localhost", port: 1080, coreType: .singbox)
            let nodes = [encrypted, second]
            let decisions = nodes.map { $0.resolveCoreCompatibility() }
            #expect(decisions.allSatisfy { $0.canLaunch })
            let checked = CoreConfigHandler.validateCombination(nodes, decisions: decisions, coreType: .SingBox)
            #expect(!checked[0].canLaunch && checked[1].canLaunch)
            #expect(checked[0].warningMessage?.contains("VLESS Encryption") == true)
        }
    }

    @Test func blockOutbound() throws {
        let block = V2rayOutbound()
        block.protocol = .blackhole
        block.tag = "block"
        block.settings = V2rayOutboundBlackhole()
        let data = Data(block.toJSON(version: XrayVersion(26, 12, 22)).utf8)
        let outbound = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(outbound["protocol"] as? String == "freedom")
        #expect(outbound["tag"] as? String == "block")
        let settings = try #require(outbound["settings"] as? [String: Any])
        let rule = try #require((settings["firewall"] as? [[String: Any]])?.first)
        #expect(rule["action"] as? String == "block")
        #expect((rule["reply"] as? [String: String])?["type"] == "http")
        #expect(block.toJSON(version: nil).contains("blackhole"))
    }

    @Test func outboundFormats() throws {
        let password = "12345678-1234-1234-1234-123456789abc"
        let protocols: [V2rayProtocolOutbound] = [.vless, .vmess, .trojan, .shadowsocks, .socks, .http]
        var config = V2rayStruct()
        config.outbounds = protocols.map { proto in
            var profile = ProfileEntity(protocol: proto, address: "127.0.0.1", port: 443, password: password)
            profile.encryption = proto == .shadowsocks ? "aes-128-gcm" : "auto"
            if proto == .socks { profile.host = "alice" }
            let outbound = V2rayOutboundHandler(from: ProfileModel(from: profile)).getOutbound()
            outbound.tag = proto.rawValue
            if proto == .http {
                outbound.protocol = .http
                outbound.settings = V2rayOutboundHttp(servers: [.init(address: profile.address, port: 443, users: [.init(user: "alice", pass: password)])])
            }
            return outbound
        }
        for version in [XrayVersion(26, 11, 9), XrayVersion(26, 12, 22)] {
            let json = config.toJSON(version: version)
            let root = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let outbounds = try #require(root["outbounds"] as? [[String: Any]])
            #expect(outbounds.count == protocols.count)
            for (proto, outbound) in zip(protocols, outbounds) {
                let settings = try #require(outbound["settings"] as? [String: Any])
                let usesID = proto == .vmess || proto == .vless
                if version < XrayVersion(26, 12, 22) {
                    #expect(settings[usesID ? "vnext" : "servers"] != nil)
                } else {
                    #expect(settings["vnext"] == nil && settings["servers"] == nil && settings["users"] == nil)
                    #expect(settings["address"] as? String == "127.0.0.1")
                    #expect(settings["port"] as? Int == 443)
                    let usesLogin = proto == .socks || proto == .http
                    #expect(settings[usesID ? "id" : usesLogin ? "pass" : "password"] as? String == password)
                    if usesLogin { #expect(settings["user"] as? String == "alice") }
                }
                if proto != .http {
                    let data = try JSONSerialization.data(withJSONObject: ["outbounds": [outbound]])
                    let profile = try #require(importFromJson(json: String(decoding: data, as: UTF8.self)))
                    #expect(profile.protocol == proto)
                    #expect(profile.password == password)
                    if proto == .socks { #expect(profile.host == "alice") }
                }
            }
        }
    }

    @Test func plaintextBoundaries() {
        var profile = ProfileEntity(protocol: .vless, address: "example.com", port: 443, password: "uuid")
        func blocked(_ version: XrayVersion = XrayVersion(26, 12, 22)) -> Bool {
            XrayCompatibilityResolver.plaintextIssue(for: profile, version: version)?.isBlocking == true
        }
        #expect(!blocked(XrayVersion(26, 6, 27)))
        #expect(blocked(XrayVersion(26, 7, 11)))
        profile.security = .reality
        #expect(!blocked())
        profile.security = .none
        profile.encryption = "mlkem768x25519plus.native.0rtt.Key"
        #expect(!blocked())
        profile.protocol = .trojan
        #expect(blocked())
        for host in ["127.0.0.1", "192.168.1.2", "::1", "fc00::1", "fe80::1", "router", "host.lan."] {
            profile.address = host
            #expect(!blocked(), "\(host)")
        }
        profile.address = "100.64.0.1"
        #expect(!blocked(XrayVersion(26, 10, 21)))
        #expect(blocked(XrayVersion(26, 10, 31)))
        profile.protocol = .vmess
        profile.encryption = "zero"
        #expect(blocked())
        profile.protocol = .shadowsocks
        profile.encryption = "plain"
        #expect(blocked())
        #expect(SingboxOutboundHandler(from: ProfileModel(from: profile)).getOutbound().method == "none")
    }

    @Test func singboxDnsMigration() {
        let input = DNSConfig(servers: ["1.1.1.1", "1.1.1.1:5353", "tls://[::1]:853", "https://dns.example:9443/query", "2001:db8::1"].map { DNSServer(address: $0) })
        let servers = SingboxConfigHandler().migratingDnsServerIfNeeded(input).servers
        #expect(servers.map(\.server) == ["1.1.1.1", "1.1.1.1", "::1", "dns.example", "2001:db8::1"])
        #expect(servers.map(\.server_port) == [nil, 5353, 853, 9443, nil])
        #expect(servers.map(\.type) == ["udp", "udp", "tls", "https", "udp"])
        #expect(servers.allSatisfy { $0.address == nil })
        #expect(servers[3].path == "/query")
    }

    @Test func singboxDnsCache() {
        var config = SingboxStruct()
        config.dns = DNSConfig(servers: [DNSServer(tag: "direct-dns", type: "udp", server: "127.0.0.1")], independent_cache: true)
        for version in [SingboxVersion(1, 13, 12), SingboxVersion(1, 14, 0)] {
            let json = config.toJSON(version: version)
            #expect(json.contains("independent_cache") == (version < SingboxVersion(1, 14, 0)))
        }
    }
}
