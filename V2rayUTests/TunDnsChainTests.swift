import Foundation
import Testing
@testable import V2rayU

/// TUN 链路（sing-box TUN → socks → 核心）相关配置生成测试。
@Suite(.serialized) struct TunDnsChainTests {

    // MARK: - 系统 DNS 占位地址

    private func withDefaults(_ keys: [UserDefaults.KEY], _ body: () throws -> Void) rethrows {
        let saved = keys.map { ($0, UserDefaults.standard.object(forKey: $0.rawValue)) }
        defer {
            for (key, value) in saved {
                if let value { UserDefaults.standard.set(value, forKey: key.rawValue) } else { UserDefaults.del(forKey: key) }
            }
        }
        try body()
    }

    @Test("System DNS placeholder is a non-DDR public resolver that is routed into TUN")
    func systemDnsPlaceholder() {
        withDefaults([.tunDnsChina, .dnsBootstrap, .tunRouteExcludeHosts, .tunDnsSystemPlaceholder]) {
            UserDefaults.del(forKey: .tunDnsSystemPlaceholder)
            UserDefaults.set(forKey: .tunDnsChina, value: "223.5.5.5")
            UserDefaults.set(forKey: .dnsBootstrap, value: "223.5.5.5")
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "114.114.114.114")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: "114.114.114.114") == "114.114.115.115")
            // 不能用被 route_exclude 的地址（tunDnsChina / bootstrap / 用户排除），否则查询绕过 TUN
            UserDefaults.set(forKey: .tunDnsChina, value: "114.114.114.114")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "114.114.115.115")
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "114.114.0.0/16, example.com")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "180.76.76.76")
            // 永远不会选用支持 DDR 的公共 DNS
            for ddr in ["1.1.1.1", "8.8.8.8", "9.9.9.9", "208.67.222.222"] {
                #expect(!TunConfigHandler.systemDnsPlaceholders.contains(ddr))
            }
        }
    }

    @Test("User-specified system DNS placeholder is used when routable, otherwise falls back (#1710)")
    func customSystemDnsPlaceholder() {
        withDefaults([.tunDnsChina, .dnsBootstrap, .tunRouteExcludeHosts, .tunDnsSystemPlaceholder]) {
            UserDefaults.set(forKey: .tunDnsChina, value: "223.5.5.5")
            UserDefaults.set(forKey: .dnsBootstrap, value: "223.5.5.5")
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "")
            UserDefaults.set(forKey: .tunDnsSystemPlaceholder, value: " 119.28.28.28 ")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "119.28.28.28")
            // 局域网 / 非 IPv4 / 被排除的地址都回退自动选择
            // 支持 DDR 的公共 DNS 会被 macOS 升级为加密 DNS 绕过 TUN（#1690）, 也不能用
            for bad in ["192.168.1.1", "10.0.0.1", "abc", "2400:3200::1", "223.5.5.5", "1.1.1.1", "1.0.0.1", "8.8.8.8", "9.9.9.9"] {
                UserDefaults.set(forKey: .tunDnsSystemPlaceholder, value: bad)
                #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "114.114.114.114")
            }
            UserDefaults.set(forKey: .tunDnsSystemPlaceholder, value: "119.28.28.28")
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "119.28.28.0/24")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == "114.114.114.114")
            // 清空即恢复默认 114
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "")
            UserDefaults.set(forKey: .tunDnsSystemPlaceholder, value: "")
            #expect(TunConfigHandler.systemDnsAddress(dhcpDns: nil) == TunConfigHandler.defaultSystemDnsPlaceholder)
        }
    }

    // MARK: - TUN remote-dns: DoH + IPv4-only when IPv6 disabled

    @Test("TUN remote DNS uses DoH and honours IPv6 setting (new DNS format)")
    func tunRemoteDnsNewFormat() throws {
        let savedIPv6 = UserDefaults.getBool(forKey: .tunEnableIPv6, default: true)
        let savedRemote = UserDefaults.get(forKey: .tunDnsRemote)
        testSingboxVersionOverride = "1.13.15"
        defer {
            testSingboxVersionOverride = nil
            UserDefaults.setBool(forKey: .tunEnableIPv6, value: savedIPv6)
            if savedRemote.isEmpty { UserDefaults.del(forKey: .tunDnsRemote) } else { UserDefaults.set(forKey: .tunDnsRemote, value: savedRemote) }
        }
        UserDefaults.set(forKey: .tunDnsRemote, value: "8.8.8.8")

        for ipv6 in [true, false] {
            UserDefaults.setBool(forKey: .tunEnableIPv6, value: ipv6)
            let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(TunConfigHandler.buildTunConfig().utf8))
            let remote = try #require(config.dns.servers.first { $0.tag == "remote-dns" })
            #expect(remote.type == "https")
            #expect(remote.server == "8.8.8.8")
            #expect(remote.path == "/dns-query")
            #expect(remote.detour == "proxy")
            let expected = ipv6 ? "prefer_ipv4" : "ipv4_only"
            #expect(config.dns.strategy == expected)
            // 规则级 strategy 不能覆盖成会返回 AAAA 的值
            for rule in config.dns.rules where rule.strategy != nil {
                #expect(rule.strategy == expected)
            }
        }
    }

    @Test("Removed OpenDNS remote DNS falls back to the default")
    func removedRemoteDnsFallsBack() throws {
        try withDefaults([.tunDnsRemote]) {
            UserDefaults.set(forKey: .tunDnsRemote, value: "208.67.222.222")
            #expect(TunConfigHandler.tunRemoteDns() == "1.1.1.1")
            let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(TunConfigHandler.buildTunConfig().utf8))
            let remote = try #require(config.dns.servers.first { $0.tag == "remote-dns" })
            #expect((remote.server ?? remote.address ?? "").contains("1.1.1.1"))
            UserDefaults.set(forKey: .tunDnsRemote, value: "9.9.9.9")
            #expect(TunConfigHandler.tunRemoteDns() == "9.9.9.9")
        }
    }

    @Test("TUN remote DNS uses DoH address in legacy DNS format")
    func tunRemoteDnsLegacyFormat() throws {
        let savedRemote = UserDefaults.get(forKey: .tunDnsRemote)
        testSingboxVersionOverride = "1.11.15"
        defer {
            testSingboxVersionOverride = nil
            if savedRemote.isEmpty { UserDefaults.del(forKey: .tunDnsRemote) } else { UserDefaults.set(forKey: .tunDnsRemote, value: savedRemote) }
        }
        UserDefaults.set(forKey: .tunDnsRemote, value: "1.1.1.1")
        let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(TunConfigHandler.buildTunConfig().utf8))
        let remote = try #require(config.dns.servers.first { $0.tag == "remote-dns" })
        #expect(remote.address == "https://1.1.1.1/dns-query")
    }

    // MARK: - 公共 Wi-Fi 网页登录

    @Test("Captive portal probe classification")
    func captiveClassify() {
        let success = "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        #expect(CaptivePortal.classify(curlOutput: success + "\n200") == .online)
        #expect(CaptivePortal.classify(curlOutput: "\n302") == .captive)
        #expect(CaptivePortal.classify(curlOutput: "<html>Hotel WiFi Login</html>\n200") == .captive)
        #expect(CaptivePortal.classify(curlOutput: "\n000") == .unknown)
        #expect(CaptivePortal.classify(curlOutput: "\n503") == .unknown)
        #expect(CaptivePortal.classify(curlOutput: "garbage") == .unknown)
    }

    @Test func captiveUnknownPreservesState() async {
        #expect(await CaptivePortal.shouldPause(status: .unknown, waiting: false) { false } == false)
        #expect(await CaptivePortal.shouldPause(status: .unknown, waiting: true) { false })
        #expect(await CaptivePortal.shouldPause(status: .online, waiting: true) { false } == false)
        #expect(await CaptivePortal.shouldPause(status: .captive, waiting: true) { true } == false)
    }

    private func network(_ dns: String?) -> PhysicalNetwork {
        PhysicalNetwork(service: "A", interface: "en0", addresses: ["192.0.2.2"], gateway: "192.0.2.1", dhcpDns: dns)
    }

    @Test func physicalSnapshot() throws {
        var values: [String: [String: Any]] = [
            PhysicalNetwork.global: ["PrimaryService": "A"],
            "State:/Network/Service/A/IPv4": ["InterfaceName": "en0", "Addresses": ["192.0.2.2"], "Router": "192.0.2.1"],
            "State:/Network/Service/A/DHCP": ["Option_6": Data([192, 0, 2, 53, 192, 0, 2, 54])]
        ]
        let original = try #require(PhysicalNetwork.snapshot(values))
        #expect(original == network("192.0.2.53"))
        values["State:/Network/Service/A/DNS"] = ["ServerAddresses": ["114.114.114.114"]]
        values["State:/Network/Service/B/IPv4"] = ["InterfaceName": "utun1", "Addresses": ["10.0.0.1"], "Router": "10.0.0.2"]
        #expect(PhysicalNetwork.snapshot(values) == original)
        for (key, value) in [("Router", "192.0.2.3" as Any), ("Addresses", ["192.0.2.4"] as Any), ("InterfaceName", "en1" as Any)] {
            var changed = values
            changed["State:/Network/Service/A/IPv4"]?[key] = value
            #expect(PhysicalNetwork.snapshot(changed) != original)
        }
        values["State:/Network/Service/A/DHCP"] = ["Option_6": Data([192, 0, 2, 55])]
        #expect(PhysicalNetwork.snapshot(values) == network("192.0.2.55"))
        values[PhysicalNetwork.global] = ["PrimaryService": "B"]
        #expect(PhysicalNetwork.snapshot(values) == network("192.0.2.55"))
        values["State:/Network/Service/C/IPv4"] = ["InterfaceName": "en1", "Addresses": ["10.1.0.1"], "Router": "10.1.0.2"]
        #expect(PhysicalNetwork.snapshot(values) == nil)
    }

    @Test func dhcpMatrix() throws {
        defer { testSingboxVersionOverride = nil }
        try withDefaults([.tunDnsChina, .tunDnsChinaMode, .tunDhcpDnsDomains, .tunRouteExcludeHosts, .dnsBootstrap]) {
            UserDefaults.set(forKey: .tunDnsChina, value: "223.5.5.5")
            UserDefaults.set(forKey: .dnsBootstrap, value: "223.5.5.5")
            UserDefaults.set(forKey: .tunRouteExcludeHosts, value: "")
            for version in ["1.11.15", "1.13.12"] {
                testSingboxVersionOverride = version
                let modern = SingboxVersionCheck.supportsNewDnsFormat()
                for mode in [TunChinaDnsMode.manual, .dhcp] {
                    UserDefaults.set(forKey: .tunDnsChinaMode, value: mode.rawValue)
                    for suffix in ["", " .internal, .corp\nexample.local "] {
                        UserDefaults.set(forKey: .tunDhcpDnsDomains, value: suffix)
                        for dns in ["192.0.2.53", nil] {
                            let plan = TunConfigHandler.DnsPlan(network: network(dns))
                            let json = TunConfigHandler.buildTunConfig(plan: plan)
                            let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(json.utf8))
                            let local = try #require(config.dns.servers.first { $0.tag == "local-dns" })
                            let expected = mode == .dhcp ? dns ?? "223.5.5.5" : "223.5.5.5"
                            #expect(modern ? local.server == expected : local.address == "udp://\(expected)")
                            #expect(!plan.exclusions.contains("192.0.2.53/32"))
                            let captive = config.dns.rules.first { $0.domain == CaptivePortal.detectionDomains }
                            #expect(captive?.server == (dns == nil ? nil : "dhcp-dns"))
                            let direct = try #require(config.route.rules.firstIndex { $0.domain == CaptivePortal.detectionDomains })
                            #expect(config.route.rules[direct].outbound == "direct")
                            #expect(try #require(config.route.rules.firstIndex { $0.action == "hijack-dns" }) < direct)
                            let rule = config.dns.rules.first { $0.domain_suffix != nil }
                            if suffix.isEmpty {
                                #expect(rule == nil)
                            } else {
                                #expect(rule?.domain_suffix == [".internal", ".corp", "example.local"])
                                if dns != nil {
                                    #expect(rule?.server == "dhcp-dns")
                                } else if modern {
                                    #expect(rule?.action == "reject")
                                } else {
                                    #expect(rule?.server == "no-dhcp")
                                    #expect(config.dns.servers.contains { $0.address == "rcode://refused" })
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func helperResults() {
        #expect(V2rayLaunch.setupTunDns("192.0.2.53") { _, _ in "Usage:" } == .incompatible)
        #expect(V2rayLaunch.setupTunDns("192.0.2.53") { _, _ in throw CommandExecutionError.executionFailed("Usage:", 1) } == .incompatible)
        #expect(V2rayLaunch.setupTunDns("192.0.2.53") { _, _ in throw CommandExecutionError.executionFailed("failed", 1) } == .failed)
        #expect(V2rayLaunch.setupTunDns("192.0.2.53") { _, args in args == ["-tun-dns-set", "192.0.2.53"] ? "" : "Usage:" } == .success)
    }

    @Test func recoveryBudget() {
        var budget = TunHandler.RecoveryBudget()
        let now = Date()
        #expect(budget.delay(at: now) == 0)
        budget.record(at: now, failed: true)
        #expect(budget.delay(at: now) == 8)
        #expect(budget.delay(at: now.addingTimeInterval(8)) == 0)
        budget.record(at: now.addingTimeInterval(8), failed: true)
        #expect(budget.delay(at: now.addingTimeInterval(8)) == 16)
        budget.record(at: now.addingTimeInterval(24), failed: true)
        #expect(budget.delay(at: now.addingTimeInterval(119)) == nil)
        #expect(budget.delay(at: now.addingTimeInterval(120)) == 0)
    }

    @Test func captiveSetting() async {
        let key = UserDefaults.KEY.tunAutoPauseForLogin
        let old = UserDefaults.standard.object(forKey: key.rawValue)
        defer { UserDefaults.standard.set(old, forKey: key.rawValue) }
        UserDefaults.del(forKey: key)
        #expect(await CaptivePortal.shouldPause { true })
        let paused = await CaptivePortal.shouldPause {
            UserDefaults.setBool(forKey: key, value: false)
            return true
        }
        #expect(!paused)
        #expect(await CaptivePortal.shouldPause { Issue.record("Unexpected login probe"); return true } == false)
    }

    @Test func dnsDiagnostics() {
        #expect(DiagnosticsViewModel.dnsStatus(code: 0, systemError: 0) == .DiagDnsOK)
        #expect(DiagnosticsViewModel.dnsStatus(code: EAI_NONAME, systemError: 0) == .DiagDnsNegative)
        #expect(DiagnosticsViewModel.dnsStatus(code: EAI_SYSTEM, systemError: ETIMEDOUT) == .DiagDnsTimeout)
        #expect(DiagnosticsViewModel.dnsStatus(code: EAI_SYSTEM, systemError: ENETUNREACH) == .DiagNoRoute)
        #expect(DiagnosticsViewModel.dnsStatus(code: EAI_AGAIN, systemError: 0) == .DiagDnsError)
    }

    // MARK: - xray behind TUN

    private func xrayConfig(tunChainMode: Bool) throws -> [String: Any] {
        let profile = ProfileEntity(protocol: .vless, address: "example.com", port: 443, password: "uuid", network: .tcp, security: .tls)
        let json = V2rayConfigHandler(tunChainMode: tunChainMode, bindInterface: "en7").toJSON(item: profile)
        return try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func outbounds(_ config: [String: Any]) -> [[String: Any]] {
        config["outbounds"] as? [[String: Any]] ?? []
    }

    private func sockopt(_ outbound: [String: Any]) -> [String: Any]? {
        (outbound["streamSettings"] as? [String: Any])?["sockopt"] as? [String: Any]
    }

    @Test("xray in TUN chain: routeOnly sniffing, own DNS for server, bound to physical interface")
    func xrayTunChainOptions() throws {
        let config = try xrayConfig(tunChainMode: true)

        for inbound in config["inbounds"] as? [[String: Any]] ?? [] where inbound["protocol"] as? String != "dokodemo-door" {
            let sniffing = try #require(inbound["sniffing"] as? [String: Any])
            #expect(sniffing["enabled"] as? Bool == true)
            #expect(sniffing["routeOnly"] as? Bool == true)
        }

        let iface = "en7"
        let proxy = try #require(outbounds(config).first { $0["protocol"] as? String == "vless" })
        let proxySockopt = try #require(sockopt(proxy))
        #expect(["UseIPv4v6", "UseIPv4"].contains(proxySockopt["domainStrategy"] as? String ?? ""))
        #expect(proxySockopt["interface"] as? String == iface)

        let freedom = try #require(outbounds(config).first { $0["protocol"] as? String == "freedom" })
        #expect(sockopt(freedom)?["interface"] as? String == iface)
        #expect(sockopt(freedom)?["domainStrategy"] == nil)

        let blackhole = try #require(outbounds(config).first { $0["tag"] as? String == "block" })
        #expect(sockopt(blackhole) == nil)
    }

    @Test("xray in TUN chain keeps user sniffing settings and drops system-resolver DNS")
    func xrayTunChainKeepsSniffingDropsLocalhost() throws {
        try withDefaults([.enableSniffing]) {
            UserDefaults.setBool(forKey: .enableSniffing, value: true)
            let config = try xrayConfig(tunChainMode: true)
            for inbound in config["inbounds"] as? [[String: Any]] ?? [] where inbound["protocol"] as? String != "dokodemo-door" {
                let sniffing = try #require(inbound["sniffing"] as? [String: Any])
                #expect(sniffing["routeOnly"] as? Bool == true)
                #expect((sniffing["destOverride"] as? [String])?.isEmpty == false)
            }
            let servers = (config["dns"] as? [String: Any])?["servers"] as? [Any] ?? []
            #expect(!servers.contains { ($0 as? String) == "localhost" })
        }
    }

    @Test("xray outside TUN keeps previous behaviour")
    func xrayNonTunUnchanged() throws {
        let config = try xrayConfig(tunChainMode: false)
        for inbound in config["inbounds"] as? [[String: Any]] ?? [] {
            #expect((inbound["sniffing"] as? [String: Any])?["routeOnly"] == nil)
        }
        for outbound in outbounds(config) {
            #expect(sockopt(outbound) == nil)
        }
    }

    // MARK: - 内核版本未知时不使用新版字段 (#1715)

    @Test("Unknown sing-box version falls back to bundled baseline, no 1.14-only fields")
    func unknownSingboxVersionFallsBack() throws {
        defer { testSingboxVersionOverride = nil }
        for raw in ["", "Unknown", "Not Found"] {
            testSingboxVersionOverride = raw
            #expect(SingboxVersionCheck.current() == SingboxVersionCheck.fallbackVersion)
            #expect(!SingboxVersionCheck.supportsTunDnsMode())
            let json = TunConfigHandler.buildTunConfig(plan: TunConfigHandler.DnsPlan(network: nil))
            let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(json.utf8))
            #expect(config.inbounds.first?.dns_mode == nil)
        }
        testSingboxVersionOverride = "sing-box version 1.13.12"
        #expect(!SingboxVersionCheck.supportsTunDnsMode())
        testSingboxVersionOverride = "sing-box version 1.14.11"
        #expect(SingboxVersionCheck.supportsTunDnsMode())
        let json = TunConfigHandler.buildTunConfig(plan: TunConfigHandler.DnsPlan(network: nil))
        let config = try JSONDecoder().decode(SingboxStruct.self, from: Data(json.utf8))
        #expect(config.inbounds.first?.dns_mode == "disabled")
    }

    // MARK: - PAC 地址带时间戳，系统每次重新拉取 (#1722)

    @Test("System PAC URL carries a cache-busting query and still matches the base URL")
    func systemPacUrlCacheBusting() {
        let base = getPacUrl()
        let system = getSystemPacUrl()
        #expect(system.hasPrefix(base + "?t="))
        #expect(system != getSystemPacUrl())
        #expect(isSamePacUrl(system, base))
        #expect(isSamePacUrl(base, base))
        #expect(!isSamePacUrl(system, "http://127.0.0.1:1/proxy.js"))
    }
}
