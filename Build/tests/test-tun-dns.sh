#!/bin/bash
# 在临时 SCPreferences 数据库上回归测试 V2rayUTool 按服务 ID 管理 TUN DNS 的逻辑。
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

sed '/^V2rayUTool.run()$/d' V2rayUTool/main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
let prefs = SCPreferencesCreate(nil, "TunDNSTest" as CFString, CommandLine.arguments[1] as CFString)!
let wifi = ["Hardware": "Wi-Fi"]
let vpn = ["Hardware": "VPN"]
let servers = kSCPropNetDNSServerAddresses as String
let journalKey = "net.yanue.V2rayU.TunDNS" as CFString

func dns(_ id: String) -> [String: Any]? {
    SCPreferencesPathGetValue(prefs, "/NetworkServices/\(id)/DNS" as CFString) as? [String: Any]
}

// 1. 混合网络服务：A 手动 DNS+SearchDomains，B/C 自动 DNS，D 非 Wi-Fi/Ethernet，E 空 DNS 字典
let fixture: [String: Any] = [
    "A": ["Interface": wifi, "DNS": [servers: ["192.0.2.1", "192.0.2.2"], "SearchDomains": ["example.test"]]],
    "B": ["Interface": wifi],
    "C": ["Interface": wifi],
    "D": ["Interface": vpn, "DNS": [servers: ["198.51.100.1"]]],
    "E": ["Interface": wifi, "DNS": [:] as [String: Any]]
]
precondition(SCPreferencesSetValue(prefs, kSCPrefNetworkServices, fixture as CFDictionary))

// 无记录时重置应为空操作
let noopPlan = V2rayUTool.planTunDns(in: prefs, address: nil, legacy: nil)!
precondition(!noopPlan.changed)

// 2. 连续两次写入同一占位地址（幂等），且更换占位地址不破坏原始快照
for _ in 0..<2 {
    precondition(V2rayUTool.stageTunDns(in: prefs, address: "192.0.2.53", legacy: nil))
    precondition(dns("A")?[servers] as? [String] == ["192.0.2.53"])
    precondition(dns("A")?["SearchDomains"] as? [String] == ["example.test"])
    precondition(dns("B")?[servers] as? [String] == ["192.0.2.53"])
    precondition(dns("D")?[servers] as? [String] == ["198.51.100.1"])
    precondition(dns("E")?[servers] as? [String] == ["192.0.2.53"])
}
precondition(V2rayUTool.stageTunDns(in: prefs, address: "192.0.2.54", legacy: nil))
precondition(dns("B")?[servers] as? [String] == ["192.0.2.54"])

// 3. TUN 运行期间用户手动修改 C 的 DNS，并为 B 添加 SearchDomains
precondition(SCPreferencesPathSetValue(prefs, "/NetworkServices/C/DNS" as CFString,
                                      [servers: ["192.0.2.99"]] as CFDictionary))
precondition(SCPreferencesPathSetValue(prefs, "/NetworkServices/B/DNS" as CFString,
                                      [servers: ["192.0.2.54"], "SearchDomains": ["corp.test"]] as CFDictionary))

// 4. 恢复：A 还原原列表与 SearchDomains，B 移除占位保留 SearchDomains，C 保留用户手动修改，D 不受影响，E 保留空字典
precondition(V2rayUTool.stageTunDns(in: prefs, address: nil, legacy: nil))
precondition(dns("A")?[servers] as? [String] == ["192.0.2.1", "192.0.2.2"])
precondition(dns("A")?["SearchDomains"] as? [String] == ["example.test"])
precondition(dns("B")?[servers] == nil)
precondition(dns("B")?["SearchDomains"] as? [String] == ["corp.test"])
precondition(dns("C")?[servers] as? [String] == ["192.0.2.99"])
precondition(dns("D")?[servers] as? [String] == ["198.51.100.1"])
precondition(dns("E") != nil && dns("E")?[servers] == nil)
precondition(SCPreferencesGetValue(prefs, journalKey) == nil)

// 5. 纯 DHCP 服务在无额外 DNS 字段时恢复后应移除整个 DNS 字典
precondition(SCPreferencesPathRemoveValue(prefs, "/NetworkServices/B/DNS" as CFString))
precondition(V2rayUTool.stageTunDns(in: prefs, address: "192.0.2.53", legacy: nil))
precondition(V2rayUTool.stageTunDns(in: prefs, address: nil, legacy: nil))
precondition(dns("B") == nil)

// 6. 所有服务在 TUN 运行期间均被用户手动修改时，重置不改 DNS 但清理 journal
precondition(V2rayUTool.stageTunDns(in: prefs, address: "192.0.2.53", legacy: nil))
for id in ["A", "B", "C", "E"] {
    precondition(SCPreferencesPathSetValue(prefs, "/NetworkServices/\(id)/DNS" as CFString,
                                          [servers: ["203.0.113.1"]] as CFDictionary))
}
let manualPlan = V2rayUTool.planTunDns(in: prefs, address: nil, legacy: nil)!
precondition(manualPlan.changed && manualPlan.actions.isEmpty && manualPlan.nextJournal.isEmpty)
precondition(V2rayUTool.applyTunDnsPlan(manualPlan, in: prefs))
precondition(SCPreferencesGetValue(prefs, journalKey) == nil)
precondition(dns("B")?[servers] as? [String] == ["203.0.113.1"])

// 7. 旧版全局快照迁移：无 journal 时仅清理匹配 legacy 占位地址的服务，不影响其他服务与 SearchDomains
let legacyFixture: [String: Any] = [
    "A": ["Interface": wifi, "DNS": [servers: ["192.0.2.1"]]],
    "B": ["Interface": wifi, "DNS": [servers: ["192.0.2.53"], "SearchDomains": ["legacy.test"]]],
    "C": ["Interface": wifi, "DNS": [servers: ["192.0.2.53"]]]
]
precondition(SCPreferencesSetValue(prefs, kSCPrefNetworkServices, legacyFixture as CFDictionary))
precondition(V2rayUTool.stageTunDns(in: prefs, address: nil, legacy: "192.0.2.53"))
precondition(dns("A")?[servers] as? [String] == ["192.0.2.1"])
precondition(dns("B")?[servers] == nil && dns("B")?["SearchDomains"] as? [String] == ["legacy.test"])
precondition(dns("C") == nil)

let manual = ["A": ["Interface": wifi, "DNS": [servers: ["8.8.8.8"]]]]
precondition(SCPreferencesSetValue(prefs, kSCPrefNetworkServices, manual as CFDictionary))
func persist(_ store: SCPreferences) -> Bool {
    if geteuid() == 0 { return SCPreferencesCommitChanges(store) }
    let keys = SCPreferencesCopyKeyList(store) as? [String] ?? []
    let values = Dictionary(uniqueKeysWithValues: keys.map { ($0, SCPreferencesGetValue(store, $0 as CFString)!) })
    return (values as NSDictionary).write(toFile: CommandLine.arguments[1], atomically: true)
}
precondition(persist(prefs))
precondition(!V2rayUTool.planTunDns(in: prefs, address: nil, legacy: nil)!.changed)
let write = V2rayUTool.planTunDns(in: prefs, address: "192.0.2.53", legacy: nil)!
precondition(!V2rayUTool.commitTunDns(write, in: prefs, commit: { _ in false }, apply: { _ in fatalError() }))
precondition(dns("A")?[servers] as? [String] == ["8.8.8.8"])
precondition(SCPreferencesGetValue(prefs, journalKey) == nil)
precondition(!V2rayUTool.commitTunDns(write, in: prefs, commit: persist, apply: { _ in false }))
let reopened = SCPreferencesCreate(nil, "Reopen" as CFString, CommandLine.arguments[1] as CFString)!
let repeatWrite = V2rayUTool.planTunDns(in: reopened, address: "192.0.2.53", legacy: nil)!
var commits = 0
precondition(V2rayUTool.commitTunDns(repeatWrite, in: reopened, commit: { store in
    commits += 1
    return persist(store)
}, apply: { _ in true }))
precondition(commits == 1)
let restore = V2rayUTool.planTunDns(in: reopened, address: nil, legacy: nil)!
precondition(!V2rayUTool.commitTunDns(restore, in: reopened, commit: persist, apply: { _ in false }))
let retry = V2rayUTool.planTunDns(in: reopened, address: nil, legacy: nil)!
precondition(retry.changed && retry.actions.isEmpty)
precondition(V2rayUTool.commitTunDns(retry, in: reopened, commit: persist, apply: { _ in true }))
SCPreferencesSynchronize(prefs)
precondition(dns("A")?[servers] as? [String] == ["8.8.8.8"])
precondition(SCPreferencesGetValue(prefs, journalKey) == nil)

print("test-tun-dns: all assertions passed")
SWIFT

swiftc "$tmp/main.swift" -o "$tmp/test"
"$tmp/test" "$tmp/preferences.plist"
