//
//  V2rayConfigHandler.swift
//  V2rayU
//
//  Created by yanue on 2024/12/14.
//

import Foundation

let defaultBootstrapDns = "223.5.5.5"
let defaultDirectDns = "https://dns.alidns.com/dns-query"
let defaultRemoteDns = "https://cloudflare-dns.com/dns-query"
let defaultDnsTargetStrategy = "Default"

let defaultSingboxDns = """
{
    "servers": [
        {"tag": "local-dns", "address": "udp://223.5.5.5"},
        {"tag": "direct-dns", "address": "udp://223.5.5.5"},
        {"tag": "remote-dns", "address": "https://cloudflare-dns.com/dns-query", "address_resolver": "local-dns", "detour": "proxy"}
    ],
    "rules": [
        {"server": "local-dns", "domain": ["localhost", "local"]}
    ],
    "final": "remote-dns",
    "independent_cache": true
}
"""

let defaultDns = """
{
    "servers": [
      {
        "address": "https://cloudflare-dns.com/dns-query",
        "domains": ["geosite:geolocation-!cn"],
        "expectIPs": ["geoip:!cn"]
      },
      {
        "address": "https://dns.google/dns-query",
        "domains": ["geosite:geolocation-!cn"],
        "expectIPs": ["geoip:!cn"]
      },
      "1.1.1.1",
      "223.5.5.5",
      "localhost"
    ],
    "disableFallbackIfMatch": true
  }
"""

func getDefaultDnsSetting() -> String {
    let builtinDns = buildDefaultDnsSetting()
    let dnsJson = UserDefaults.get(forKey: .dnsServers, defaultValue: builtinDns)
    return isLegacyBuiltinDns(dnsJson) ? builtinDns : dnsJson
}

func getDefaultSingboxDnsSetting() -> String {
    let builtinDns = buildDefaultSingboxDnsSetting()
    let dnsJson = UserDefaults.get(forKey: .dnsJsonSingbox, defaultValue: builtinDns)
    return isLegacyBuiltinSingboxDns(dnsJson) ? builtinDns : dnsJson
}

func getDnsDirectSetting() -> String {
    UserDefaults.get(forKey: .dnsDirect, defaultValue: defaultDirectDns)
}

func getDnsRemoteSetting() -> String {
    UserDefaults.get(forKey: .dnsRemote, defaultValue: defaultRemoteDns)
}

func getDnsBootstrapSetting() -> String {
    UserDefaults.get(forKey: .dnsBootstrap, defaultValue: defaultBootstrapDns)
}

func getDnsDirectStrategySetting() -> String {
    UserDefaults.get(forKey: .dnsDirectStrategy, defaultValue: defaultDnsTargetStrategy)
}

func getDnsProxyStrategySetting() -> String {
    UserDefaults.get(forKey: .dnsProxyStrategy, defaultValue: defaultDnsTargetStrategy)
}

func buildDefaultDnsSetting() -> String {
    buildDefaultDnsSetting(
        directDns: getDnsDirectSetting(),
        remoteDns: getDnsRemoteSetting(),
        bootstrapDns: getDnsBootstrapSetting()
    )
}

func buildDefaultDnsSetting(directDns: String, remoteDns: String, bootstrapDns: String) -> String {
    let directDns = directDns.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultDirectDns : directDns.trimmingCharacters(in: .whitespacesAndNewlines)
    let remoteDns = remoteDns.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultRemoteDns : remoteDns.trimmingCharacters(in: .whitespacesAndNewlines)
    let bootstrapDns = bootstrapDns.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultBootstrapDns : bootstrapDns.trimmingCharacters(in: .whitespacesAndNewlines)

    return """
    {
        "servers": [
          {
            "address": "\(remoteDns)",
            "domains": ["geosite:geolocation-!cn"],
            "expectIPs": ["geoip:!cn"]
          },
          {
            "address": "https://dns.google/dns-query",
            "domains": ["geosite:geolocation-!cn"],
            "expectIPs": ["geoip:!cn"]
          },
          {
            "address": "\(directDns)",
            "domains": ["geosite:cn", "geosite:private"],
            "expectIPs": ["geoip:cn", "geoip:private"],
            "skipFallback": true
          },
          "1.1.1.1",
          "\(bootstrapDns)",
          "localhost"
        ],
        "disableFallbackIfMatch": true
      }
    """
}

func buildDefaultSingboxDnsSetting() -> String {
    buildDefaultSingboxDnsSetting(
        directDns: getDnsDirectSetting(),
        remoteDns: getDnsRemoteSetting(),
        bootstrapDns: getDnsBootstrapSetting()
    )
}

func buildDefaultSingboxDnsSetting(directDns directDnsValue: String, remoteDns remoteDnsValue: String, bootstrapDns bootstrapDnsValue: String) -> String {
    let bootstrapDns = bootstrapDnsValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultBootstrapDns : bootstrapDnsValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let remoteDns = normalizedSingboxDoH(remoteDnsValue.trimmingCharacters(in: .whitespacesAndNewlines), defaultHost: "cloudflare-dns.com", defaultPath: "/dns-query")

    let useNewFormat = SingboxVersionCheck.supportsNewDnsFormat()
    if useNewFormat {
        return """
        {
            "servers": [
                {"tag": "local-dns", "type": "udp", "server": "\(bootstrapDns)"},
                {"tag": "direct-dns", "type": "udp", "server": "\(bootstrapDns)"},
                {"tag": "remote-dns", "type": "https", "server": "\(remoteDns.host)", "path": "\(remoteDns.path)", "domain_resolver": "local-dns", "detour": "proxy"}
            ],
            "rules": [
                {"server": "local-dns", "domain": ["localhost", "local"]}
            ],
            "final": "remote-dns",
            "independent_cache": true
        }
        """
    }
    return """
    {
        "servers": [
            {"tag": "local-dns", "address": "udp://\(bootstrapDns)"},
            {"tag": "direct-dns", "address": "udp://\(bootstrapDns)"},
            {"tag": "remote-dns", "address": "https://\(remoteDns.host)\(remoteDns.path)", "address_resolver": "local-dns", "detour": "proxy"}
        ],
        "rules": [
            {"server": "local-dns", "domain": ["localhost", "local"]}
        ],
        "final": "remote-dns",
        "independent_cache": true
    }
    """
}

private func normalizedSingboxDoH(_ value: String, defaultHost: String, defaultPath: String) -> (host: String, path: String) {
    guard let url = URL(string: value), let host = url.host, !host.isEmpty else {
        return (value.isEmpty ? defaultHost : value, defaultPath)
    }
    let path = url.path.isEmpty ? defaultPath : url.path
    return (host, path)
}

func saveDnsBasicSettings(direct: String, remote: String, bootstrap: String, directStrategy: String, proxyStrategy: String) {
    UserDefaults.set(forKey: .dnsDirect, value: direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultDirectDns : direct.trimmingCharacters(in: .whitespacesAndNewlines))
    UserDefaults.set(forKey: .dnsRemote, value: remote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultRemoteDns : remote.trimmingCharacters(in: .whitespacesAndNewlines))
    UserDefaults.set(forKey: .dnsBootstrap, value: bootstrap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultBootstrapDns : bootstrap.trimmingCharacters(in: .whitespacesAndNewlines))
    UserDefaults.set(forKey: .dnsDirectStrategy, value: normalizeDnsTargetStrategy(directStrategy))
    UserDefaults.set(forKey: .dnsProxyStrategy, value: normalizeDnsTargetStrategy(proxyStrategy))
}

func normalizeDnsTargetStrategy(_ strategy: String) -> String {
    let allowed = ["Default", "AsIs", "UseIP", "UseIPv4", "UseIPv6"]
    return allowed.contains(strategy) ? strategy : defaultDnsTargetStrategy
}

func getFreedomDomainStrategySetting() -> String {
    let strategy = normalizeDnsTargetStrategy(getDnsDirectStrategySetting())
    return strategy == "Default" ? "AsIs" : strategy
}

func getLatencyTestURLString() -> String {
    let url = UserDefaults.get(forKey: .pingTestURL, defaultValue: defaultPingTestURL)
    return URL(string: url) == nil ? defaultPingTestURL : url
}

private func isLegacyBuiltinDns(_ dnsJson: String) -> Bool {
    guard let data = dnsJson.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let servers = json["servers"] as? [Any] else {
        return false
    }

    var hasGoogle = false
    var hasCloudflare = false
    var hasTencentForCN = false
    var hasAli = false
    var hasLocalhost = false

    for server in servers {
        if let server = server as? String {
            hasGoogle = hasGoogle || server == "8.8.8.8"
            hasCloudflare = hasCloudflare || server == "1.1.1.1"
            hasTencentForCN = hasTencentForCN || server == "119.29.29.29"
            hasAli = hasAli || server == defaultBootstrapDns
            hasLocalhost = hasLocalhost || server == "localhost"
        } else if let server = server as? [String: Any],
                  let address = server["address"] as? String,
                  let domains = server["domains"] as? [String] {
            hasTencentForCN = hasTencentForCN || (address == "119.29.29.29" && domains.contains("geosite:cn"))
        }
    }

    return (servers.count == 3 && hasGoogle && hasCloudflare && hasTencentForCN) ||
        (servers.count == 3 && hasCloudflare && hasAli && hasLocalhost) ||
        (servers.count == 4 && hasCloudflare && hasTencentForCN && hasAli)
}

private func isLegacyBuiltinSingboxDns(_ dnsJson: String) -> Bool {
    guard let data = dnsJson.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let servers = json["servers"] as? [[String: Any]] else {
        return false
    }

    let tags = Set(servers.compactMap { $0["tag"] as? String })
    return tags == Set(["default-dns", "china-dns", "fakedns"])
}

class V2rayConfigHandler {
    var v2ray: V2rayStruct = V2rayStruct()
    var isValid = false

    var error = ""
    var errors: [String] = []

    // base
    var logLevel: V2rayLogLevel = .info
    var socksPort = "1080"
    var socksHost = "127.0.0.1"
    var httpPort = "1087"
    var httpHost = "127.0.0.1"
    var enableSocks = true
    var enableUdp = false
    var enableMux = false
    var enableSniffing = false
    var enableMixedPort = false
    var mixedPort = "1080"
    var mux = 8
    var forPing = false
    var enableTun = false // (暂时不用)这里是xray的tun功能, 但需要单独设置系统路由,需要涉及到代理服务器ip,比较麻烦,因此用sing-box的tun功能->xray的socks作为替换
    var tunChainMode = false // 运行在 sing-box TUN 之后（TUN → socks → xray），见 applyTunChainOptions

    // Initialization
    private let bindInterface: String?

    init(enableTun: Bool = false, tunChainMode: Bool = false, bindInterface: String? = nil) {
        self.bindInterface = bindInterface
        self.enableMux = UserDefaults.getBool(forKey: .enableMux)
        self.enableUdp = UserDefaults.getBool(forKey: .enableUdp)
        self.enableSniffing = UserDefaults.getBool(forKey: .enableSniffing)
        self.enableMixedPort = isMixedProxyPortEnabled()

        self.httpPort = String(getHttpProxyPort())
        self.socksPort = String(getSocksProxyPort())
        self.mixedPort = String(getMixedProxyPort())

        self.mux = UserDefaults.getInt(forKey: .muxConcurrent ,defaultValue: 8)
        self.enableTun = enableTun
        self.tunChainMode = tunChainMode

        self.logLevel = UserDefaults.getEnum(forKey: .v2rayLogLevel, type: V2rayLogLevel.self, defaultValue: .info)

        self.socksHost = getListenAddress()
        self.httpHost = getListenAddress()
    }

    // ping配置
    func toJSON(item: ProfileEntity, httpPort: String) -> String {
        toJSON(item: item, httpPort: httpPort, latencyPort: nil)
    }

    // ping配置: latencyPort 为测速用的 latency-in SOCKS 入站端口
    func toJSON(item: ProfileEntity, httpPort: String, latencyPort: String?) -> String {
        self.forPing = true
        self.enableSocks = false
        self.httpPort = String(httpPort)
        let outbound = V2rayOutboundHandler(from: ProfileModel(from: item)).getOutbound()
        self.combine(_outbounds: [outbound])
        if let latencyPort {
            addLatencyInbound(port: latencyPort)
        }
        return self.v2ray.toJSON()
    }

    // 单个配置
    func toJSON(item: ProfileEntity) -> String {
        let outbound = V2rayOutboundHandler(from: ProfileModel(from: item)).getOutbound()
        self.combine(_outbounds: [outbound])
        return self.v2ray.toJSON()
    }

    // 组合配置
    func toJSON(items: [ProfileEntity]) -> String {
        var _outbounds: [V2rayOutbound] = []
        for (_, item) in items.enumerated() {
            let outbound = V2rayOutboundHandler(from: ProfileModel(from: item)).getOutbound()
            _outbounds.append(outbound)
        }
        self.combine(_outbounds: _outbounds)
        return self.v2ray.toJSON()
    }

    func combine(_outbounds: [V2rayOutbound]) {
        // base
        self.v2ray.log.loglevel = V2rayLogLevel(rawValue: UserDefaults.get(forKey: .v2rayLogLevel)) ?? V2rayLogLevel.info
        if !self.forPing {
            self.v2ray.log.access = coreLogFilePath
            self.v2ray.log.error = coreLogFilePath
        }
        // ------------------------------------- inbound start ---------------------------------------------

        let useMixedInbound = !self.forPing && self.enableMixedPort && !self.enableTun && xraySocksInboundAcceptsHttp()

        var inbounds: [V2rayInbound] = []
        if useMixedInbound {
            // 混合端口用 socks 入站实现(v1.8.24+ 同时处理 HTTP 代理请求)，旧版用独立 HTTP + SOCKS
            let inMixed = getInbound(protocol: .socks, listen: self.httpHost, port: self.mixedPort, enableSniffing: self.enableSniffing, tag: "mixed-in")
            inbounds.append(inMixed)
        } else {
            if !self.forPing && self.httpPort == self.socksPort {
                self.httpPort = String((Int(self.socksPort) ?? 1080) + 1)
            }
            let inHttp = getInbound(protocol: .http, listen: self.httpHost, port: self.httpPort , enableSniffing: self.enableSniffing, tag: "http-in")
            inbounds.append(inHttp)
        }
        // for ping just use http
        if !self.forPing {
            if self.enableTun {
                let inTun = getInbound(protocol: .tun, listen: "", port: "",enableSniffing: false)
                inbounds.append(inTun)
                let inApi = getInbound(protocol: .dokodemoDoor, listen: "127.0.0.1", port: coreApiPort, enableSniffing: false, tag: "metrics_in")
                inbounds.append(inApi)
            } else if !useMixedInbound {
                let inSocks = getInbound(protocol: .socks, listen: self.socksHost, port: self.socksPort , enableSniffing: self.enableSniffing, tag: "socks-in")
                inbounds.append(inSocks)
                let inApi = getInbound(protocol: .dokodemoDoor, listen: "127.0.0.1", port: coreApiPort, enableSniffing: false, tag: "metrics_in")
                inbounds.append(inApi)
            } else {
                let inApi = getInbound(protocol: .dokodemoDoor, listen: "127.0.0.1", port: coreApiPort, enableSniffing: false, tag: "metrics_in")
                inbounds.append(inApi)
            }
        }
        self.v2ray.inbounds = inbounds

        // ------------------------------------- inbound end ----------------------------------------------
       
        // outbounds
        var outbounds: [V2rayOutbound] = []
        outbounds.append(contentsOf: _outbounds)
        if !self.forPing {
            // outbound Freedom
            let outboundFreedom = V2rayOutbound()
            outboundFreedom.protocol = .freedom
            outboundFreedom.tag = "direct"
            outboundFreedom.settings = V2rayOutboundFreedom(domainStrategy: getFreedomDomainStrategySetting())

            // outbound Blackhole
            let outboundBlackhole = V2rayOutbound()
            outboundBlackhole.protocol = .blackhole
            outboundBlackhole.tag = "block"
            outboundBlackhole.settings = V2rayOutboundBlackhole()
            
            // 添加
            outbounds.append(outboundFreedom)
            outbounds.append(outboundBlackhole)
        }

        self.v2ray.outbounds = outbounds
        var dns = self.getDns() // dns：ping 配置也需要，避免默认海外 DNS 拖慢节点/测速域名解析
        self.applyProxyServerDnsRules(to: &dns, outbounds: _outbounds)
        self.v2ray.dns = dns
        // ------------------------------------- routing start --------------------------------------------
        if !self.forPing {
            self.v2ray.routing = RoutingManager().getRunning() // 路由
            self.v2ray.stats = V2rayStats() // 开启统计
            self.v2ray.metrics = v2rayMetrics() // 启用 metrics,用于请求统计数据
            self.v2ray.policy = V2rayPolicy() // 统计规则
            // 实时延迟: 由 RealtimeLatencyMonitor 经此入站保持长连接测速(替代每次新建连接的 observatory)
            self.addLatencyInbound(port: String(findFreePort()))
            self.applyTunChainOptions()
        }
        // ------------------------------------- routing end ----------------------------------------------
    }

    /// TUN 模式下 xray 位于 sing-box TUN 之后，TUN 交给 socks 的目标只有 IP。针对这条链路：
    /// 1. 入站 sniffing routeOnly：用嗅探到的域名匹配 geosite 规则，但仍连接原 IP。
    ///    TUN 下必须开启（否则所有域名规则失效）；routeOnly 不改连接目标，保留用户其余嗅探设置。
    ///    （override 方式会让 freedom 用域名重新走系统解析器，国内网站显著变慢）
    /// 2. 代理出站 sockopt.domainStrategy：用 xray 内置 DNS 解析服务器域名，不走 macOS 系统解析器
    ///    （系统解析器在 TUN/DNS 切换期间会卡住，xray 拨号超时 16s 并重试）。
    /// 3. 代理/直连出站 sockopt.interface：绑定物理网卡，出站流量不再进入 TUN，
    ///    不依赖 TUN 启动后数秒才生效的 process_name 匹配（否则会形成路由环路）。
    ///    网卡变化时由 V2rayLaunch 重新生成配置并重启核心。
    /// 4. DNS 去掉 "localhost"（即 macOS 系统解析器）：其余服务器失败时不再回退到系统解析器。
    func applyTunChainOptions() {
        guard self.tunChainMode else { return }
        if var inbounds = self.v2ray.inbounds {
            for i in inbounds.indices where inbounds[i].protocol != .dokodemoDoor {
                var sniffing = inbounds[i].sniffing ?? V2rayInboundSniffing()
                sniffing.enabled = true
                sniffing.routeOnly = true
                inbounds[i].sniffing = sniffing
            }
            self.v2ray.inbounds = inbounds
        }
        if var dns = self.v2ray.dns, let servers = dns.servers {
            let filtered = servers.filter { server in
                switch server {
                case .address(let address): return address != "localhost"
                case .detailed(let detail): return detail.address != "localhost"
                }
            }
            if !filtered.isEmpty {
                dns.servers = filtered
                self.v2ray.dns = dns
            }
        }
        let proxyStrategy = xrayProxyDomainStrategy()
        for outbound in self.v2ray.outbounds ?? [] {
            switch outbound.protocol {
            case .blackhole, .dns:
                continue
            case .freedom:
                guard let bindInterface else { continue }
                var stream = outbound.streamSettings ?? V2rayStreamSettings()
                var sockopt = stream.sockopt ?? V2rayStreamSettingSockopt()
                sockopt.interface = bindInterface
                stream.sockopt = sockopt
                outbound.streamSettings = stream
            default:
                // 链式代理的后续节点经由上一跳拨号，不直接连网卡，也不在本地解析服务器域名
                if outbound.streamSettings?.sockopt?.dialerProxy != nil { continue }
                var stream = outbound.streamSettings ?? V2rayStreamSettings()
                var sockopt = stream.sockopt ?? V2rayStreamSettingSockopt()
                sockopt.domainStrategy = proxyStrategy
                if let bindInterface { sockopt.interface = bindInterface }
                stream.sockopt = sockopt
                outbound.streamSettings = stream
            }
        }
        logger.info("applyTunChainOptions: interface=\(self.bindInterface ?? "nil"), domainStrategy=\(proxyStrategy)")
    }

    /// UseIPv4v6 自 Xray v1.8.6 起支持（IPv6-only 服务器可回退 IPv6），更早版本用 UseIPv4。
    private func xrayProxyDomainStrategy() -> String {
        guard let version = XrayCompatibilityResolver.currentVersion() else { return "UseIPv4" }
        return version >= XrayVersion(1, 8, 6) ? "UseIPv4v6" : "UseIPv4"
    }

    private func xraySupportsMixedProtocol() -> Bool {
        guard let version = XrayCompatibilityResolver.currentVersion() else {
            return false
        }
        return version >= XrayVersion(24, 12, 31)
    }

    /// socks 入站是否同时处理 HTTP 代理请求：Xray v1.8.24 起支持（实测 v1.8.23 不支持）。
    /// 主混合端口生成的是 socks 入站，不依赖 mixed 别名；原来按 v24.12.31 判断，
    /// 中间版本会退回独立 HTTP + SOCKS 端口，而系统代理仍指向混合端口，导致 HTTP 代理连不上 (#1649)
    private func xraySocksInboundAcceptsHttp() -> Bool {
        guard let version = XrayCompatibilityResolver.currentVersion() else {
            return false
        }
        return version >= XrayVersion(1, 8, 24)
    }

    /// 测速专用 SOCKS 入站(latency-in), 路由第一条规则强制走 proxy, 不受分流规则影响
    private func addLatencyInbound(port: String) {
        let inLatency = getInbound(protocol: .socks, listen: "127.0.0.1", port: port, enableSniffing: false, tag: latencyInboundTag)
        self.v2ray.inbounds?.append(inLatency)
        var latencyRule = V2rayRoutingRule()
        latencyRule.inboundTag = [latencyInboundTag]
        latencyRule.outboundTag = "proxy"
        latencyRule.domain = nil
        latencyRule.ip = nil
        self.v2ray.routing.rules.insert(latencyRule, at: 0)
    }

    func toJSON(combination resolved: CombinedConfigResolved) -> String {
        self.v2ray.log.loglevel = V2rayLogLevel(rawValue: UserDefaults.get(forKey: .v2rayLogLevel)) ?? V2rayLogLevel.info
        self.v2ray.log.access = coreLogFilePath
        self.v2ray.log.error = coreLogFilePath

        let listenAddress = getListenAddress()
        let enableSniffing = UserDefaults.getBool(forKey: .enableSniffing)
        var inbounds: [V2rayInbound] = []
        var outbounds: [V2rayOutbound] = []
        var comboRules: [V2rayRoutingRule] = []
        var balancers: [V2rayRoutingBalancer] = []
        var subjectSelector: [String] = []
        // 同一个 WireGuard 节点在多个分组里只生成一份(同一私钥两个设备会抢会话), 其余分组复用它的 tag
        var wireGuardTags: [String: String] = [:]

        for (groupIndex, resolvedGroup) in resolved.groups.enumerated() {
            let inboundTag = "combo-in-\(groupIndex)-\(resolvedGroup.group.inboundType.rawValue)-\(resolvedGroup.group.port)"
            // Xray v24.12.31+ 支持 mixed 协议别名，旧版回退 socks
            let proto: V2rayProtocolInbound = resolvedGroup.group.inboundType.v2rayProtocol == .mixed && !xraySupportsMixedProtocol() ? .socks : resolvedGroup.group.inboundType.v2rayProtocol
            let inbound = getInbound(
                protocol: proto,
                listen: listenAddress,
                port: String(resolvedGroup.group.port),
                enableSniffing: enableSniffing,
                tag: inboundTag
            )
            inbounds.append(inbound)

            let isChain = resolved.isChain(resolvedGroup)
            var outboundTags: [String] = []
            for (profileIndex, profile) in resolvedGroup.profiles.enumerated() {
                // 链式后续节点要经由上一跳拨号, 路径不同, 不能复用
                let dialsDirectly = !isChain || outboundTags.isEmpty
                if profile.protocol == .wireguard, dialsDirectly, let existingTag = wireGuardTags[profile.uuid] {
                    // 同一分组里放了两次时不重复加入 selector/均衡器
                    if !outboundTags.contains(existingTag) { outboundTags.append(existingTag) }
                    continue
                }
                let outboundTag = resolved.outboundTag(groupIndex: groupIndex, profileIndex: profileIndex)
                let outbound = V2rayOutboundHandler(from: ProfileModel(from: profile)).getOutbound()
                outbound.tag = outboundTag
                // 链式代理: 当前节点经由上一个节点拨号
                if isChain, let previousTag = outboundTags.last {
                    Self.setDialerProxy(outbound, tag: previousTag)
                }
                outbounds.append(outbound)
                outboundTags.append(outboundTag)
                if profile.protocol == .wireguard, dialsDirectly { wireGuardTags[profile.uuid] = outboundTag }
                // 链式只观测出口(即整条链)
                if !isChain || profileIndex == resolvedGroup.profiles.count - 1 {
                    subjectSelector.append(outboundTag)
                }
            }

            var rule = V2rayRoutingRule()
            rule.type = "field"
            rule.inboundTag = [inboundTag]
            rule.domain = nil
            rule.ip = nil

            if isChain {
                rule.outboundTag = outboundTags.last
            } else if outboundTags.count == 1 {
                rule.outboundTag = outboundTags[0]
            } else {
                let balancerTag = "combo-balancer-\(groupIndex)"
                rule.outboundTag = nil
                rule.balancerTag = balancerTag
                var strat = resolved.combination.balancerStrategy.isEmpty ? "roundRobin" : resolved.combination.balancerStrategy
                if strat == "roundRobin", let version = XrayCompatibilityResolver.currentVersion(), version < XrayVersion(1, 8, 7) {
                    strat = "random"
                }
                balancers.append(V2rayRoutingBalancer(
                    selector: outboundTags,
                    strategy: V2rayRoutingBalancerStrategy(type: strat),
                    tag: balancerTag,
                    fallbackTag: outboundTags.first
                ))
            }
            comboRules.append(rule)
        }

        let wireGuardProxyTag = resolved.wireGuardProxyTag
        if wireGuardProxyTag != nil {
            // WireGuard 不能复制一份(见 wireGuardProxyTag); xray 没有 selector, 下面把路由规则里的 "proxy" 改指向已有的那个
        } else if let previousTag = resolved.chainProxyPreviousTag, let exitProfile = resolved.groups.first?.profiles.last {
            // 首组为链式时，"proxy"(路由规则/远程 DNS 使用)同样走整条链: 复制出口节点并经由出口的上一跳拨号
            let proxyFallback = V2rayOutboundHandler(from: ProfileModel(from: exitProfile)).getOutbound()
            proxyFallback.tag = "proxy"
            Self.setDialerProxy(proxyFallback, tag: previousTag)
            outbounds.append(proxyFallback)
        } else if let firstProfile = resolved.firstProfile {
            let proxyFallback = V2rayOutboundHandler(from: ProfileModel(from: firstProfile)).getOutbound()
            proxyFallback.tag = "proxy"
            outbounds.append(proxyFallback)
        }

        // Add default proxy inbounds
        if self.enableMixedPort && xraySocksInboundAcceptsHttp() {
            // 混合端口用 socks 入站实现(v1.8.24+ 同时处理 HTTP 代理请求)，旧版用独立 HTTP + SOCKS
            inbounds.append(getInbound(protocol: .socks, listen: self.httpHost, port: self.mixedPort, enableSniffing: enableSniffing, tag: "mixed-in"))
        } else {
            if self.httpPort == self.socksPort {
                self.httpPort = String((Int(self.socksPort) ?? 1080) + 1)
            }
            inbounds.append(getInbound(protocol: .http, listen: self.httpHost, port: self.httpPort, enableSniffing: enableSniffing, tag: "http-in"))
            inbounds.append(getInbound(protocol: .socks, listen: self.socksHost, port: self.socksPort, enableSniffing: enableSniffing, tag: "socks-in"))
        }

        let inApi = getInbound(protocol: .dokodemoDoor, listen: "127.0.0.1", port: coreApiPort, enableSniffing: false, tag: "metrics_in")
        inbounds.append(inApi)

        let outboundFreedom = V2rayOutbound()
        outboundFreedom.protocol = .freedom
        outboundFreedom.tag = "direct"
        outboundFreedom.settings = V2rayOutboundFreedom(domainStrategy: getFreedomDomainStrategySetting())

        let outboundBlackhole = V2rayOutbound()
        outboundBlackhole.protocol = .blackhole
        outboundBlackhole.tag = "block"
        outboundBlackhole.settings = V2rayOutboundBlackhole()

        outbounds.append(outboundFreedom)
        outbounds.append(outboundBlackhole)

        self.v2ray.inbounds = inbounds
        self.v2ray.outbounds = outbounds
        var dns = self.getDns()
        self.applyProxyServerDnsRules(to: &dns, outbounds: outbounds)
        self.v2ray.dns = dns

        var routing = RoutingManager().getRunning()
        var existingRules = routing.rules.filter { $0.inboundTag != ["metrics_in"] }
        if let wireGuardProxyTag {
            for index in existingRules.indices where existingRules[index].outboundTag == "proxy" {
                existingRules[index].outboundTag = wireGuardProxyTag
            }
        }
        var apiRule = V2rayRoutingRule()
        apiRule.type = "field"
        apiRule.inboundTag = ["metrics_in"]
        apiRule.outboundTag = "metrics_out"
        apiRule.domain = nil
        apiRule.ip = nil
        routing.rules = [apiRule] + comboRules + existingRules
        routing.balancers = balancers.isEmpty ? routing.balancers : (routing.balancers ?? []) + balancers
        self.v2ray.routing = routing

        self.v2ray.stats = V2rayStats()
        self.v2ray.metrics = v2rayMetrics()
        self.v2ray.policy = V2rayPolicy()
        var observatory = V2rayObservatory()
        observatory.subjectSelector = subjectSelector.isEmpty ? ["proxy"] : subjectSelector
        observatory.probeUrl = getLatencyTestURLString()
        self.v2ray.observatory = observatory
        self.applyTunChainOptions()

        return self.v2ray.toJSON()
    }

    func getDns() -> V2rayDns {
        let dnsJson = getDefaultDnsSetting()
        if let jsonData = dnsJson.data(using: .utf8) {
            do {
                let decoder = JSONDecoder()
                let dns = try decoder.decode(V2rayDns.self, from: jsonData)
                return dns
            } catch {
                logger.info("解析 JSON 失败: \(error)")
            }
        }
        return V2rayDns()
    }

    private func applyProxyServerDnsRules(to dns: inout V2rayDns, outbounds: [V2rayOutbound]) {
        let domains = proxyServerDomains(from: outbounds)
        guard !domains.isEmpty else { return }

        var servers = dns.servers ?? []
        for domain in domains {
            let exists = servers.contains { server in
                if case .detailed(let detail) = server {
                    return detail.address == defaultBootstrapDns && detail.domains?.contains(domain) == true
                }
                return false
            }
            if exists { continue }

            let detail = V2rayDns.Server.ServerDetail(
                address: defaultBootstrapDns,
                port: nil,
                domains: [domain],
                expectIPs: nil,
                skipFallback: true,
                clientIP: nil,
                queryStrategy: nil
            )
            servers.insert(.detailed(detail), at: 0)
        }
        dns.servers = servers
    }

    private func proxyServerDomains(from outbounds: [V2rayOutbound]) -> [String] {
        var domains: [String] = []

        func appendIfDomain(_ address: String) {
            let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, isDomain(str: value), !isIPAddressLiteral(value), !domains.contains(value) else { return }
            domains.append(value)
        }

        for outbound in outbounds where outbound.tag == "proxy" || outbound.tag?.hasPrefix("combo-out-") == true || outbound.tag?.hasPrefix("combo-chain-") == true {
            // 链式代理的后续节点由上一跳解析服务器域名
            if outbound.streamSettings?.sockopt?.dialerProxy != nil { continue }
            switch outbound.settings {
            case let settings as V2rayOutboundTrojan:
                settings.servers.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundHysteria2:
                appendIfDomain(settings.address)
            case let settings as V2rayOutboundVMess:
                settings.vnext.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundVLess:
                settings.vnext.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundShadowsocks:
                settings.servers.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundSocks:
                settings.servers.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundHttp:
                settings.servers.forEach { appendIfDomain($0.address) }
            case let settings as V2rayOutboundWireGuard:
                settings.peers.forEach { appendIfDomain(WireGuardUri.host(ofEndpoint: $0.endpoint)) }
            default:
                break
            }
        }

        return domains
    }

    /// 链式代理: 让 outbound 经由指定 tag 的出站拨号(sockopt.dialerProxy，保留自身传输层配置)
    static func setDialerProxy(_ outbound: V2rayOutbound, tag: String) {
        var stream = outbound.streamSettings ?? V2rayStreamSettings()
        var sockopt = stream.sockopt ?? V2rayStreamSettingSockopt()
        sockopt.dialerProxy = tag
        stream.sockopt = sockopt
        outbound.streamSettings = stream
    }

    func getInbound(`protocol`: V2rayProtocolInbound, listen: String, port: String, enableSniffing:Bool, tag: String? = nil) -> V2rayInbound {
        var inbound = V2rayInbound()
        if `protocol` != .tun {
            inbound.tag = tag
            inbound.listen = listen
            inbound.port = port
        }
        inbound.protocol = `protocol`
        if enableSniffing {
            inbound.sniffing = V2rayInboundSniffing()
        }
        return inbound
    }
}

func isIPAddressLiteral(_ value: String) -> Bool {
    if isIp(str: value) { return true }
    return value.contains(":") && value.range(of: "^[0-9a-fA-F:.]+$", options: .regularExpression) != nil
}
