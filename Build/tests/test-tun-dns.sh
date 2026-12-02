#!/bin/bash
# Exercise the helper against a disposable preferences database on macOS.
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed '/^V2rayUTool.run()$/d' V2rayUTool/main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
let prefs = SCPreferencesCreate(nil, "TunDNSTest" as CFString, CommandLine.arguments[1] as CFString)!
let hardware = ["Hardware": "Wi-Fi"]
let servers = "ServerAddresses"
let fixture: [String: Any] = [
    "A": ["Interface": hardware, "DNS": [servers: ["192.0.2.1"], "SearchDomains": ["example.test"]]],
    "B": ["Interface": hardware],
    "C": ["Interface": hardware]
]
precondition(SCPreferencesSetValue(prefs, kSCPrefNetworkServices, fixture as CFDictionary))
func dns(_ id: String) -> [String: Any]? {
    SCPreferencesPathGetValue(prefs, "/NetworkServices/\(id)/DNS" as CFString) as? [String: Any]
}
for _ in 0..<2 {
    precondition(V2rayUTool.stageTunDns(in: prefs, address: "192.0.2.53", legacy: nil))
    precondition(dns("B")?[servers] as? [String] == ["192.0.2.53"])
}
precondition(SCPreferencesPathSetValue(prefs, "/NetworkServices/C/DNS" as CFString,
                                      [servers: ["192.0.2.99"]] as CFDictionary))
precondition(V2rayUTool.stageTunDns(in: prefs, address: nil, legacy: nil))
precondition(dns("A")?[servers] as? [String] == ["192.0.2.1"])
precondition(dns("A")?["SearchDomains"] as? [String] == ["example.test"])
precondition(dns("B") == nil)
precondition(dns("C")?[servers] as? [String] == ["192.0.2.99"])
SWIFT
swiftc "$tmp/main.swift" -o "$tmp/test"
"$tmp/test" "$tmp/preferences.plist"
