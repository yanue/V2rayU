//
//  ProfileModel.swift
//  V2rayU
//
//  Created by yanue on 2025/11/11.
//

import SwiftUI

@dynamicMemberLookup
final class ProfileModel: ObservableObject, Identifiable {
    @Published var entity: ProfileEntity
    private var automaticPort = false
    private var automaticSecurity = false
    private var automaticH3 = false
    var id: String { entity.uuid }

    init(from entity: ProfileEntity) {
        self.entity = entity
    }

    convenience init(editing entity: ProfileEntity) {
        self.init(from: Self.editorDefaults(entity))
        automaticH3 = (entity.protocol == .hysteria2 || entity.protocol == .tuic) && self.entity.alpn == .h3
    }

    static func newServer() -> ProfileModel {
        let model = ProfileModel(editing: ProfileEntity(protocol: .trojan, port: 443, security: .tls, allowInsecure: false))
        model.automaticPort = true
        model.automaticSecurity = true
        return model
    }

    var editingProtocol: V2rayProtocolOutbound {
        get { entity.protocol }
        set {
            guard newValue != entity.protocol else { return }
            var updated = entity
            if updated.protocol == .hysteria2 && updated.network == .hysteria2 { updated.network = .tcp }
            if automaticH3 { updated.alpn = .h2h1 }
            automaticH3 = (newValue == .hysteria2 || newValue == .tuic) && updated.alpn == .h2h1
            if automaticPort { updated.port = newValue == .trojan ? 443 : 0 }
            if automaticSecurity { updated.security = newValue == .trojan ? .tls : .none }
            updated.protocol = newValue
            entity = Self.editorDefaults(updated)
        }
    }

    private static func editorDefaults(_ source: ProfileEntity) -> ProfileEntity {
        var updated = source
        switch updated.protocol {
        case .hysteria2, .tuic, .anytls, .naive:
            if updated.security == .none { updated.security = .tls }
            updated.network = updated.protocol == .hysteria2 ? .hysteria2 : .tcp
            if (updated.protocol == .hysteria2 || updated.protocol == .tuic) && updated.alpn == .h2h1 {
                updated.alpn = .h3
            }
            if updated.protocol == .tuic {
                if TuicUri.normalizedCongestionControl(updated.encryption).isEmpty { updated.encryption = "" }
                if TuicUri.normalizedUdpRelayMode(updated.path).isEmpty { updated.path = "" }
            }
        case .wireguard:
            updated.security = .none
            updated.network = .tcp
        default:
            break
        }
        return updated
    }

    var coreSelection: ProfileCoreSelection {
        get { entity.coreType ?? .auto }
        set {
            if coreSelection != newValue { entity.coreType = newValue }
        }
    }

    subscript<T>(dynamicMember keyPath: KeyPath<ProfileEntity, T>) -> T {
        entity[keyPath: keyPath]
    }

    subscript<T>(dynamicMember keyPath: WritableKeyPath<ProfileEntity, T>) -> T {
        get { entity[keyPath: keyPath] }
        set {
            if keyPath == \ProfileEntity.port { automaticPort = false }
            if keyPath == \ProfileEntity.security { automaticSecurity = false }
            if keyPath == \ProfileEntity.alpn { automaticH3 = false }
            entity[keyPath: keyPath] = newValue
        }
    }

    func toEntity() -> ProfileEntity { entity }

    func clone() -> ProfileModel {
        ProfileModel(from: self.toEntity())
    }
}
