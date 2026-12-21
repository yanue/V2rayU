//
//  UserDefaults.swift
//  V2rayU
//
//  Created by yanue on 2024/12/25.
//  Copyright © 2024 yanue. All rights reserved.

import Foundation

extension UserDefaults {
    enum KEY: String {
        // v2ray-core version
        case v2rayCoreVersion
        // v2ray-core turn on status
        case v2rayTurnOn
        // v2ray-core log level
        case v2rayLogLevel

        // auth check version
        case autoCheckVersion
        // auto launch after login
        case autoLaunch
        // auto clear logs
        case autoClearLog
        // auto update servers
        case autoUpdateServers
        // auto select Fastest server
        case autoSelectFastestServer
        // pac|manual|global
        case runMode
        // last run mode before turning off
        case lastRunMode
        // enable Traffic Statistics
        case enableStat
        // show speed in menu bar
        case showSpeedOnTray
        // show latency in menu bar
        case showLatencyOnTray
        // show country flag icon
        case showCountryFlag
        // status bar refresh interval (seconds)
        case latencyCheckInterval
        // base settings
        // allowLAN
        case allowLAN
        // http port
        case localHttpPort
        // sock port
        case localSockPort
        // mixed http+socks port
        case mixedPort
        // enable mixed http+socks port
        case enableMixedPort
        // pac Port
        case localPacPort
        // dns servers
        case dnsServers
        // dns basic settings
        case dnsDirect
        case dnsRemote
        case dnsBootstrap
        case dnsDirectStrategy
        case dnsProxyStrategy
        // enable udp
        case enableUdp
        // enable mux
        case enableMux
        // enable Sniffing
        case enableSniffing
        // mux Concurrent
        case muxConcurrent
        // gfwPacListUrl
        case gfwPacListUrl
        // capability rules remote base url
        case capabilityRulesBaseURL
        // capability rules last successful update date (yyyy-MM-dd)
        case capabilityRulesUpdateDate
        // rule-set (geoip/geosite/.srs) auto update
        case ruleSetSources
        case ruleSetAutoUpdate
        case ruleSetUpdateInterval
        case ruleSetUpdateDate
        // download speed test url
        case speedTestUrl
        case backupLastExport

        // MARK: - Test settings
        case latencyTestConcurrency
        case pingTestURL
        case udpTestURL
        case currentConnectionTestURL

        // selected routing uuid
        case runningRouting
        // selected profile uuid
        case runningProfile
        // selected combined config uuid
        case runningCombination

        // MARK: - TUN settings
        // tun interface address
        case tunAddress
        // tun IPv6 interface address
        case tunAddressIPv6
        // tun mtu
        case tunMtu
        // tun stack (system/gvisor/mixed)
        case tunStack
        // tun remote dns server (国外 DNS, 通过代理)
        case tunDnsRemote
        // tun china dns server
        case tunDnsChina
        // tun 国内 DNS 来源 (manual=用 tunDnsChina, dhcp=跟随当前网络 DHCP 下发的 DNS)
        case tunDnsChinaMode
        // 强制走 dhcp-dns 的域名后缀列表(换行/逗号分隔), 用于内网域名
        case tunDhcpDnsDomains
        // TUN 期间写入系统 DNS 的占位地址, 默认 114.114.114.114, 清空即恢复默认 (见 TunConfigHandler.systemDnsAddress)
        case tunDnsSystemPlaceholder
        // TUN 期间本程序写入的系统 DNS 值, 及写入前用户的原始 DNS(空格分隔, 空=DHCP)。
        // 持久化以便异常退出后仍能准确恢复。
        case tunDnsSetValue
        case tunDnsOriginal
        // 旧版本残留系统 DNS 的一次性迁移是否已完成
        case tunDnsLegacyMigrated
        // 调试用: 网页登录检测改为请求该 URL（模拟登录页）。正常为空
        case debugCaptiveProbeURL
        // tun strict_route (强制路由), 默认开启; 网络切换异常时可关闭
        case tunStrictRoute
        // hosts, IP addresses, or CIDRs that bypass the TUN route
        case tunRouteExcludeHosts
        // executable process names that should bypass or use the proxy in TUN mode
        case tunDirectProcessNames
        case tunProxyProcessNames
        // application bundle paths whose processes should bypass or use the proxy in TUN mode
        case tunDirectApplicationPaths
        case tunProxyApplicationPaths
        case tunDefaultOutbound
        // tun log level
        case tunLogLevel
        // tun enable IPv6
        case tunEnableIPv6
        // tun IPv6 开启时是否弹 Chrome 提醒
        case tunShowIPv6Reminder

        // sing-box dns json config
        case dnsJsonSingbox
        // pinnedPeerCertSha256 successful refresh timestamps by profile uuid
        case certPinRefreshTimestamps
    }

    static func del(forKey key: KEY) {
        UserDefaults.standard.removeObject(forKey: key.rawValue)
    }

    static func setInt(forKey key: KEY, value: Int) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }

    static func getInt(forKey key: KEY, defaultValue: Int = 0) -> Int {
        let num = UserDefaults.standard.integer(forKey: key.rawValue)
        if num != 0 {
            return num
        }
        return defaultValue
    }

    static func setBool(forKey key: KEY, value: Bool) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }

    static func getBool(forKey key: KEY) -> Bool {
        return UserDefaults.standard.bool(forKey: key.rawValue)
    }

    static func getBool(forKey key: KEY, default defaultValue: Bool) -> Bool {
            guard UserDefaults.standard.object(forKey: key.rawValue) != nil else {
                return defaultValue
            }
            return UserDefaults.standard.bool(forKey: key.rawValue)
    }

    static func set(forKey key: KEY, value: String) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }

    static func get(forKey key: KEY, defaultValue: String = "") -> String {
        let rawValue = UserDefaults.standard.string(forKey: key.rawValue)
        if let value = rawValue, !value.isEmpty {
            return value
        }
        return defaultValue
    }

    static func setStringArray(forKey key: KEY, value: [String]) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }

    static func getStringArray(forKey key: KEY) -> [String] {
        UserDefaults.standard.stringArray(forKey: key.rawValue) ?? []
    }

    // MARK: 获取枚举类型
    static func getEnum<T: RawRepresentable>(forKey key: KEY, type: T.Type, defaultValue: T) -> T where T.RawValue == String {
        guard let rawValue = UserDefaults.standard.string(forKey: key.rawValue),
              let enumValue = T(rawValue: rawValue) else {
            return defaultValue
        }
        return enumValue
    }
}
