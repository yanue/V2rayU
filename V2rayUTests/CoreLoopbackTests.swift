import Foundation
import Testing
@testable import V2rayU

@Suite(.enabled(if: ProcessInfo.processInfo.environment["V2RAYU_LOOPBACK"] == "1"))
struct CoreLoopbackTests {
    private let password = "12345678-1234-1234-1234-123456789abc"

    private func fixtures(core: CoreType, directory: URL) throws {
        let protocols: [V2rayProtocolOutbound] = [.vless, .vmess, .trojan, .shadowsocks, .socks]
        let profiles = protocols.enumerated().map { index, proto in
            var profile = ProfileEntity(uuid: proto.rawValue, protocol: proto, address: "127.0.0.1", port: 20000 + index, password: password)
            profile.encryption = proto == .shadowsocks ? "aes-128-gcm" : "auto"
            if proto == .socks { profile.host = "alice" }
            return profile
        }
        func write(_ name: String, _ json: String) throws {
            try json.write(to: directory.appendingPathComponent(name + ".json"), atomically: true, encoding: .utf8)
        }
        for mode in [CombinedOutboundMode.chain, .balance] {
            let nodes = mode == .chain ? [profiles[4], profiles[2]] : [profiles[0], profiles[1]]
            let group = CombinedInboundOutboundGroup(inboundType: .socks, port: 21000, outboundProfileUUIDs: nodes.map(\.uuid))
            let resolved = CombinedConfigResolved(combination: CombinedConfigEntity(groups: [group], outboundMode: mode),
                groups: [.init(group: group, profiles: nodes)], coreType: core, warningMessage: nil, canLaunch: true)
            try write(mode.rawValue, CoreConfigHandler().toJSON(combination: resolved))
        }
        if core == .XrayCore {
            var config = V2rayStruct()
            let http = V2rayOutbound()
            http.protocol = .http
            http.tag = "http"
            http.settings = V2rayOutboundHttp(servers: [.init(address: "127.0.0.1", port: 20005, users: [.init(user: "alice", pass: password)])])
            let block = V2rayOutbound()
            block.protocol = .blackhole
            block.tag = "block"
            block.settings = V2rayOutboundBlackhole()
            config.outbounds = profiles.map { profile in
                let outbound = V2rayOutboundHandler(from: ProfileModel(from: profile)).getOutbound()
                outbound.tag = profile.uuid
                return outbound
            } + [http, block]
            try write("protocols", config.toJSON())
        } else {
            var config = SingboxStruct()
            config.outbounds = profiles.map { profile in
                var outbound = SingboxOutboundHandler(from: ProfileModel(from: profile)).getOutbound()
                outbound.tag = profile.uuid
                return outbound
            }
            try write("protocols", config.toJSON())
            try write("tun", TunConfigHandler.buildTunConfig(plan: .init(network: nil)))
        }
    }

    @Test func realCoreMatrix() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        for core in [CoreType.XrayCore, .SingBox] {
            let versions = core == .XrayCore ? CompatibilityTestConfig.xrayVersions : CompatibilityTestConfig.singboxVersions
            try #require(!versions.isEmpty)
            for version in versions {
                let binary = CompatibilityTestConfig.binaryPath(core: core, version: version)
                try #require(files.isExecutableFile(atPath: binary), "\(binary)")
                let folder = directory.appendingPathComponent(core == .XrayCore ? "xray-\(version)" : "sing-\(version)")
                try files.createDirectory(at: folder, withIntermediateDirectories: false)
                try files.createSymbolicLink(at: folder.appendingPathComponent("core"), withDestinationURL: URL(fileURLWithPath: binary))
                try V2rayOutboundHandler.$testCoreVersionOverride.withValue(XrayVersion(version)) {
                    try SingboxVersionCheck.$testVersion.withValue(version) {
                        try fixtures(core: core, directory: folder)
                    }
                }
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [CompatibilityTestConfig.projectRoot + "/Build/tests/core-loopback.py", directory.path, getCoreFile(mode: .SingBox)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        print(log)
        let failures = log.split(separator: "\n").filter { $0.hasPrefix("FAIL") }
        #expect(process.terminationStatus == 0, "\(failures.isEmpty ? String(log.suffix(1500)) : failures.joined(separator: "\n"))")
    }
}
