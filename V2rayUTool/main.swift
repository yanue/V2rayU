//
//  main.swift
//  V2rayUTool
//
//  Created by yanue on 2018/12/19.
//  Copyright © 2018 yanue. All rights reserved.
//

import Cocoa
import SystemConfiguration

var authRef: AuthorizationRef?
let _version = "4.1.0"

class V2rayUTool: NSObject {
    static let usage = "Usage: \n V2rayUTool -mode <global|manual|pac|off> -pac <url> -http-port <port> -sock-port <port> \n V2rayUTool -dns-setup <ip> \n V2rayUTool -dns-restore <ip1> [ip2] ... \n V2rayUTool -dns-clear \n V2rayUTool version"

    enum RunMode: String {
        case global
        case manual
        case pac
        case off
    }

    static func run() {
        let arguments = CommandLine.arguments
        if arguments.count > 1 {
            if arguments[1] == "-v" || arguments[1] == "version" {
                print(_version)
                return
            }
        }
        if arguments.count >= 2 {
            switch arguments[1] {
            case "-tun-dns-set" where arguments.count == 3:
                exit(updateTunDns(address: arguments[2], legacy: nil) ? 0 : 1)
            case "-tun-dns-reset" where arguments.count == 2 || arguments.count == 3:
                exit(updateTunDns(address: nil, legacy: arguments.dropFirst(2).first) ? 0 : 1)
            case "-dns-setup" where arguments.count >= 3:
                dnsSetup(address: arguments[2])
                return
            case "-dns-restore" where arguments.count >= 3:
                dnsRestore(addresses: Array(arguments.dropFirst(2)))
                return
            case "-dns-clear":
                dnsSetup(address: nil)
                return
            default:
                break
            }
        }

        if arguments.count < 9 {
            print(self.usage)
            return
        }

        let modeArg = arguments[2]
        let pac = arguments[4]
        let httpPort = arguments[6]
        let sockPort = arguments[8]
        let mode = self.RunMode(rawValue: modeArg) ?? .manual

        self.setProxy(mode: mode, pacUrl: pac, httpPort: httpPort, sockPort: sockPort)
    }

    static func setProxy(mode: RunMode, pacUrl: String, httpPort: String, sockPort: String) {
        let authErr = AuthorizationCreate(nil, nil, [.interactionAllowed, .extendRights, .preAuthorize], &authRef)
        if (authErr != noErr) {
            authRef = nil;
            NSLog("Error when create authorization");
            return;
        } else {
            if (authRef == nil) {
                NSLog("No authorization has been granted to modify network configuration");
                return;
            }

            // set system proxy
            let prefRef = SCPreferencesCreateWithAuthorization(kCFAllocatorDefault, "V2rayU" as CFString, nil, authRef)!
            let sets = SCPreferencesGetValue(prefRef, kSCPrefNetworkServices)!

            var proxies = [NSObject: AnyObject]()

            // global proxy
            if mode == .global {
                // socks
                if sockPort != "" && Int(sockPort) ?? 0 > 1024 {
                    proxies[kCFNetworkProxiesSOCKSEnable] = 1 as NSNumber
                    proxies[kCFNetworkProxiesSOCKSProxy] = "127.0.0.1" as AnyObject?
                    proxies[kCFNetworkProxiesSOCKSPort] = Int(sockPort)! as NSNumber
                    proxies[kCFNetworkProxiesExcludeSimpleHostnames] = 1 as NSNumber
                }

                // check http port
                if httpPort != "" && Int(httpPort) ?? 0 > 1024 {
                    // http
                    proxies[kCFNetworkProxiesHTTPEnable] = 1 as NSNumber
                    proxies[kCFNetworkProxiesHTTPProxy] = "127.0.0.1" as AnyObject?
                    proxies[kCFNetworkProxiesHTTPPort] = Int(httpPort)! as NSNumber
                    proxies[kCFNetworkProxiesExcludeSimpleHostnames] = 1 as NSNumber

                    // https
                    proxies[kCFNetworkProxiesHTTPSEnable] = 1 as NSNumber
                    proxies[kCFNetworkProxiesHTTPSProxy] = "127.0.0.1" as AnyObject?
                    proxies[kCFNetworkProxiesHTTPSPort] = Int(httpPort)! as NSNumber
                    proxies[kCFNetworkProxiesExcludeSimpleHostnames] = 1 as NSNumber
                }
            }

            // pac mode
            if mode == .pac {
                proxies[kCFNetworkProxiesProxyAutoConfigURLString] = pacUrl as AnyObject
                proxies[kCFNetworkProxiesProxyAutoConfigEnable] = 1 as NSNumber
            }

            sets.allKeys!.forEach { (key) in
                let dict = sets.object(forKey: key)!
                let hardware = (dict as AnyObject).value(forKeyPath: "Interface.Hardware")

                if hardware != nil && ["AirPort", "Wi-Fi", "Ethernet"].contains(hardware as! String) {
                    SCPreferencesPathSetValue(prefRef, "/\(kSCPrefNetworkServices)/\(key)/\(kSCEntNetProxies)" as CFString, proxies as CFDictionary)
                }
            }
            

            // commit to system preferences.
            let commitRet = SCPreferencesCommitChanges(prefRef)
            let applyRet = SCPreferencesApplyChanges(prefRef)
            
            SCPreferencesSynchronize(prefRef)

            Swift.print("after SCPreferencesCommitChanges: commitRet = \(commitRet), applyRet = \(applyRet)")
        }
    }

    // MARK: - DNS

    // Store ownership and the DNS change in the same locked preferences transaction.
    // Only ServerAddresses belongs to TUN; preserve search domains and other keys.
    static func updateTunDns(address: String?, legacy: String?) -> Bool {
        guard AuthorizationCreate(nil, nil, [.interactionAllowed, .extendRights, .preAuthorize], &authRef) == noErr,
              let authRef,
              let prefs = SCPreferencesCreateWithAuthorization(nil, "V2rayU" as CFString, nil, authRef) else { return false }
        guard SCPreferencesLock(prefs, true) else { return false }
        defer { SCPreferencesUnlock(prefs) }
        SCPreferencesSynchronize(prefs)
        if address == nil && legacy == nil && SCPreferencesGetValue(prefs, tunDnsJournal) == nil { return true }
        guard stageTunDns(in: prefs, address: address, legacy: legacy) else { return false }
        return SCPreferencesCommitChanges(prefs) && SCPreferencesApplyChanges(prefs)
    }

    private static let tunDnsJournal = "net.yanue.V2rayU.TunDNS" as CFString

    static func stageTunDns(in prefs: SCPreferences, address: String?, legacy: String?) -> Bool {
        guard let services = SCPreferencesGetValue(prefs, kSCPrefNetworkServices) as? [String: NSDictionary] else { return false }
        let journal = tunDnsJournal
        let records = SCPreferencesGetValue(prefs, journal) as? [String: [String: Any]] ?? [:]
        var next = [String: [String: Any]]()
        let servers = kSCPropNetDNSServerAddresses as String
        for (id, service) in services {
            let record = records[id]
            let hardware = service.value(forKeyPath: "Interface.Hardware") as? String ?? ""
            guard record != nil || ["AirPort", "Wi-Fi", "Ethernet"].contains(hardware) else { continue }
            let dnsPath = "/NetworkServices/\(id)/DNS" as CFString
            let existing = service["DNS"] as? [String: Any]
            var dns = existing ?? [:]
            let current = dns[servers] as? [String]
            let previous = record?["placeholder"] as? String
            let owned = previous.map { current == [$0] } ?? false
            if let address {
                var snapshot = owned ? (record ?? [:]) : ["hadDNS": existing != nil]
                if !owned { snapshot["original"] = current }
                snapshot["placeholder"] = address
                next[id] = snapshot
                dns[servers] = [address]
            } else if owned {
                dns[servers] = record?["original"]
            } else if record == nil, let legacy, current == [legacy] {
                // Old global snapshots cannot identify which service supplied them.
                dns.removeValue(forKey: servers)
            } else {
                continue
            }
            if dns.isEmpty && record?["hadDNS"] as? Bool != true {
                guard SCPreferencesPathRemoveValue(prefs, dnsPath) else { return false }
            } else {
                guard SCPreferencesPathSetValue(prefs, dnsPath, dns as CFDictionary) else { return false }
            }
        }
        if next.isEmpty {
            if !records.isEmpty && !SCPreferencesRemoveValue(prefs, journal) { return false }
        } else if !SCPreferencesSetValue(prefs, journal, next as CFDictionary) { return false }
        return true
    }

    static func dnsSetup(address: String?) {
        let authErr = AuthorizationCreate(nil, nil, [.interactionAllowed, .extendRights, .preAuthorize], &authRef)
        guard authErr == noErr, authRef != nil else {
            NSLog("DNS setup: authorization failed")
            return
        }
        let prefRef = SCPreferencesCreateWithAuthorization(kCFAllocatorDefault, "V2rayU" as CFString, nil, authRef)!
        guard let sets = SCPreferencesGetValue(prefRef, kSCPrefNetworkServices) else { return }

        var dnsDict: [NSObject: AnyObject] = [:]
        if let addr = address {
            dnsDict[kSCPropNetDNSServerAddresses] = [addr] as NSObject
        } else {
            dnsDict[kSCPropNetDNSServerAddresses] = [] as NSObject
        }

        sets.allKeys!.forEach { key in
            let dict = sets.object(forKey: key)!
            let hardware = (dict as AnyObject).value(forKeyPath: "Interface.Hardware")
            if hardware != nil && ["AirPort", "Wi-Fi", "Ethernet"].contains(hardware as! String) {
                SCPreferencesPathSetValue(prefRef, "/\(kSCPrefNetworkServices)/\(key)/\(kSCEntNetDNS)" as CFString, dnsDict as CFDictionary)
            }
        }

        SCPreferencesCommitChanges(prefRef)
        SCPreferencesApplyChanges(prefRef)
        SCPreferencesSynchronize(prefRef)
        Swift.print("DNS setup: \(address ?? "empty")")
    }

    static func dnsRestore(addresses: [String]) {
        let authErr = AuthorizationCreate(nil, nil, [.interactionAllowed, .extendRights, .preAuthorize], &authRef)
        guard authErr == noErr, authRef != nil else {
            NSLog("DNS restore: authorization failed")
            return
        }
        let prefRef = SCPreferencesCreateWithAuthorization(kCFAllocatorDefault, "V2rayU" as CFString, nil, authRef)!
        guard let sets = SCPreferencesGetValue(prefRef, kSCPrefNetworkServices) else { return }

        var dnsDict: [NSObject: AnyObject] = [:]
        if !addresses.isEmpty {
            dnsDict[kSCPropNetDNSServerAddresses] = addresses as NSObject
        } else {
            dnsDict[kSCPropNetDNSServerAddresses] = [] as NSObject
        }

        sets.allKeys!.forEach { key in
            let dict = sets.object(forKey: key)!
            let hardware = (dict as AnyObject).value(forKeyPath: "Interface.Hardware")
            if hardware != nil && ["AirPort", "Wi-Fi", "Ethernet"].contains(hardware as! String) {
                SCPreferencesPathSetValue(prefRef, "/\(kSCPrefNetworkServices)/\(key)/\(kSCEntNetDNS)" as CFString, dnsDict as CFDictionary)
            }
        }

        SCPreferencesCommitChanges(prefRef)
        SCPreferencesApplyChanges(prefRef)
        SCPreferencesSynchronize(prefRef)
        Swift.print("DNS restore: \(addresses.joined(separator: ", "))")
    }
}

V2rayUTool.run()
