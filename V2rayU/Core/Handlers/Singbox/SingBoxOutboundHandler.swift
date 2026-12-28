//
//  SingBoxOutboundHandler.swift
//  V2rayU
//
//  Created by yanue on 2026/1/7.
//


import Foundation

class SingboxOutboundHandler {
    private var profile: ProfileModel

    init(from profile: ProfileModel) {
        self.profile = profile
    }

    func getOutbound() -> SingboxOutbound {
        switch profile.protocol {
        case .trojan:
            return buildTrojan()
        case .vless:
            return buildVless()
        case .vmess:
            return buildVmess()
        case .shadowsocks:
            return buildShadowsocks()
        case .socks:
            return buildSocks()
        case .freedom:
            return SingboxOutbound(type: "direct", tag: "direct")
        case .blackhole:
            return SingboxOutbound(type: "block", tag: "block")
        case .http, .dns:
            // http 和 dns 不支持作为 outbound 使用，返回一个默认的 direct 出站
            return SingboxOutbound(type: "direct", tag: "direct")
        case .hysteria2:
            return buildHysteria2()
        case .anytls:
            return buildAnyTLS()
        case .naive:
            return buildNaive()
        case .tuic:
            return buildTuic()
        case .wireguard:
            return buildWireGuard()
        }
    }

    private func buildTrojan() -> SingboxOutbound {
        return SingboxOutbound(
            type: "trojan",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            tls: buildTLS(),
            transport: buildTransport()
        )
    }

    private func buildVless() -> SingboxOutbound {
        return SingboxOutbound(
            type: "vless",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            uuid: profile.password, // vless 用 id
            flow: profile.flow,
            tls: buildTLS(),
            transport: buildTransport()
        )
    }

    private func buildVmess() -> SingboxOutbound {
        return SingboxOutbound(
            type: "vmess",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            uuid: profile.password, // vmess 用 id
            security: profile.encryption.isEmpty ? "auto" : profile.encryption,
            alter_id: profile.alterId,
            global_padding: true,
            authenticated_length: true,
            tls: buildTLS(),
            transport: buildTransport()
        )
    }

    private func buildShadowsocks() -> SingboxOutbound {
        return SingboxOutbound(
            type: "shadowsocks",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            method: profile.encryption.lowercased() == "plain" ? "none" : profile.encryption,
            tls: buildTLS(),
            transport: buildTransport()
        )
    }

    private func buildSocks() -> SingboxOutbound {
        return SingboxOutbound(
            type: "socks",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            username: profile.host
        )
    }

    private func buildTLS() -> TLSConfig? {
        guard profile.security == .tls || profile.security == .reality else { return nil }
        
        var tls = TLSConfig(
            enabled: true,
            server_name: profile.sni.isEmpty ? profile.address : profile.sni,
            insecure: profile.allowInsecure,
            alpn: profile.entity.getAlpn(),
            utls: UTLSConfig(
                enabled: true,
                fingerprint: profile.fingerprint.rawValue
            ),
            reality: nil
        )
        
        if profile.security == .reality {
            tls.reality = RealityConfig(
                enabled: true,
                public_key: profile.publicKey,
                short_id: profile.shortId.isEmpty ? nil : profile.shortId,
                spider_x: profile.spiderX.isEmpty ? nil : profile.spiderX
            )
        }
        
        return tls
    }

    // Transport
    private func buildTransport() -> TransportConfig? {
        switch profile.network {
        case .tcp: // tcp不支持配置
            return nil
            
        case .ws:
            return TransportConfig(
                type: "ws",
                path: profile.path.isEmpty ? nil : profile.path,
                headers: profile.host.isEmpty ? nil : ["Host": profile.host]
            )
            
        case .h2:
            return TransportConfig(
                type: "http",
                path: profile.path.isEmpty ? nil : profile.path,
                host: profile.host.isEmpty ? nil : [profile.host]
            )
            
        case .grpc:
            return TransportConfig(
                type: "grpc",
                service_name: profile.path.isEmpty ? nil : profile.path
            )
            
        case .xhttp:
            return TransportConfig(
                type: "xhttp",
                path: profile.path.isEmpty ? nil : profile.path,
                headers: profile.host.isEmpty ? nil : ["Host": profile.host],
            )
            
        case .quic:
            return TransportConfig(
                type: "quic",
                path: profile.path.isEmpty ? nil : profile.path // key
            )
            
        case .kcp:
            return TransportConfig(
                type: "kcp",
                path: profile.path.isEmpty ? nil : profile.path // seed
            )
            
        case .domainsocket:
            return TransportConfig(type: "domainsocket")

        case .hysteria2:
            // Hysteria2 has its own transport, not configured here
            return nil
        }
    }

    private func buildHysteria2() -> SingboxOutbound {
        let hyConfig = profile.getHysteria2Config()

        var obfs: Hysteria2ObfsConfig?
        if !hyConfig.obfsPassword.isEmpty {
            obfs = Hysteria2ObfsConfig(
                type: "salamander",
                password: hyConfig.obfsPassword
            )
        }

        let upMbps = Int(hyConfig.bandwidthUp.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression))
        let downMbps = Int(hyConfig.bandwidthDown.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression))

        return SingboxOutbound(
            type: "hysteria2",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            tls: TLSConfig(
                enabled: true,
                server_name: profile.sni.isEmpty ? profile.address : profile.sni,
                insecure: profile.allowInsecure
            ),
            up_mbps: upMbps,
            down_mbps: downMbps,
            obfs: obfs,
            hop_interval: hyConfig.hopInterval > 0 ? "\(hyConfig.hopInterval)s" : nil
        )
    }

    private func buildAnyTLS() -> SingboxOutbound {
        return SingboxOutbound(
            type: "anytls",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            tls: TLSConfig(
                enabled: true,
                server_name: profile.sni.isEmpty ? profile.address : profile.sni,
                insecure: profile.allowInsecure,
                alpn: profile.entity.getAlpn(),
                utls: UTLSConfig(
                    enabled: true,
                    fingerprint: profile.fingerprint.rawValue
                )
            )
        )
    }

    private func buildNaive() -> SingboxOutbound {
        return SingboxOutbound(
            type: "naive",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            username: profile.host.isEmpty ? nil : profile.host,
            tls: TLSConfig(
                enabled: true,
                server_name: profile.sni.isEmpty ? profile.address : profile.sni,
                insecure: profile.allowInsecure,
                alpn: profile.entity.getAlpn()
            )
        )
    }

    /// TUIC v5: UUID 存在 host, 拥塞控制存在 encryption, UDP 转发模式存在 path
    private func buildTuic() -> SingboxOutbound {
        // TUIC 必须带 ALPN: 表单里选了空或从别的协议切过来时用 h3
        var entity = profile.entity
        entity.alpn = TuicUri.normalizedAlpn(entity.alpn.rawValue)
        var outbound = SingboxOutbound(
            type: "tuic",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port,
            password: profile.password,
            uuid: profile.host,
            tls: TLSConfig(
                enabled: true,
                server_name: profile.sni.isEmpty ? profile.address : profile.sni,
                insecure: profile.allowInsecure,
                alpn: entity.getAlpn()
            )
        )
        // 从别的协议切过来时 encryption/path 可能是旧值(如 none、/ws), 不认识的不写, 否则 sing-box 启动失败
        let congestion = TuicUri.normalizedCongestionControl(profile.encryption)
        let udpRelay = TuicUri.normalizedUdpRelayMode(profile.path)
        outbound.congestion_control = congestion.isEmpty ? nil : congestion
        outbound.udp_relay_mode = udpRelay.isEmpty ? nil : udpRelay
        return outbound
    }

    /// 生成旧版 wireguard outbound, 新版本在 SingboxStruct.toJSON 里转成 endpoint
    private func buildWireGuard() -> SingboxOutbound {
        let wg = profile.entity.getWireGuardConfig()
        var outbound = SingboxOutbound(
            type: "wireguard",
            tag: "proxy",
            server: profile.address,
            server_port: profile.port
        )
        outbound.local_address = WireGuardUri.localAddresses(wg.localAddress)
        outbound.private_key = profile.password
        outbound.peer_public_key = profile.publicKey
        outbound.pre_shared_key = wg.preSharedKey.isEmpty ? nil : wg.preSharedKey
        outbound.reserved = WireGuardUri.parseReserved(wg.reserved)
        outbound.mtu = wg.mtu > 0 ? wg.mtu : nil
        return outbound
    }

}
