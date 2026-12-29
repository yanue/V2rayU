//
//  ProfileStore.swift
//  V2rayU
//
//  Created by yanue on 2025/11/11.
//

import Foundation
import GRDB

/// 封装 ProfileEntity 的数据库操作
struct ProfileStore: StoreProtocol {
    typealias Entity = ProfileEntity

    static let shared = ProfileStore()

    let dbReader: DatabaseReader
    let dbWriter: DatabaseWriter

    init(database: AppDatabase = .shared) {
        dbReader = database.reader
        dbWriter = database.dbWriter
    }
    
    @discardableResult
    func insert(_ entity: ProfileEntity) -> Bool {
        var trimmed = entity
        trimmed.trimFields()
        do {
            try dbWriter.write { db in
                try trimmed.insert(db)
            }
            return true
        } catch {
            logger.error("ProfileStore.insert error: \(error)")
            return false
        }
    }

    @discardableResult
    func upsert(_ entity: ProfileEntity) -> Bool {
        var trimmed = entity
        trimmed.trimFields()
        do {
            try dbWriter.write { db in
                try trimmed.save(db)
            }
            return true
        } catch {
            logger.error("ProfileStore.upsert error: \(error)")
            return false
        }
    }

    @discardableResult
    func insertMany(_ items: [ProfileEntity]) -> Bool {
        let trimmed = items.map { var e = $0; e.trimFields(); return e }
        do {
            try dbWriter.write { db in
                for item in trimmed {
                    try item.save(db)
                }
            }
            return true
        } catch {
            logger.error("ProfileStore.insertMany error: \(error)")
            return false
        }
    }

    // MARK: - Query

    static func duplicateUUIDs(in profiles: [ProfileEntity]) -> [String] {
        var seen = Set<ProfileEntity>()
        return profiles.compactMap { item in
            var key = item
            key.uuid = ""
            key.remark = ""
            key.sort = 0
            key.shareUri = ""
            key.speed = -1
            key.downloadSpeed = 0
            key.serverIp = ""
            key.serverRegion = ""
            key.todayUp = 0
            key.todayDown = 0
            key.totalUp = 0
            key.totalDown = 0
            key.lastUpdate = .distantPast
            return seen.insert(key).inserted ? nil : item.uuid
        }
    }

    func deleteDuplicates(confirmed: Set<String>) throws -> [String] {
        guard !confirmed.isEmpty else { return [] }
        return try dbWriter.write { db in
            let profiles = try ProfileEntity.order(ProfileEntity.Columns.sort.asc).fetchAll(db)
            let ids = Self.duplicateUUIDs(in: profiles).filter(confirmed.contains)
            if !ids.isEmpty {
                try ProfileEntity.filter(ids.contains(ProfileEntity.Columns.uuid)).deleteAll(db)
            }
            return ids
        }
    }
    
    // 获取当前正在运行配置
    func getRunning() -> ProfileEntity? {
        var item: ProfileEntity?
        // 获取当前运行配置
        let runningProfile = UserDefaults.get(forKey: .runningProfile)
        if !runningProfile.isEmpty {
            // 根据uuid获取配置
            item = fetchOne(uuid: runningProfile)
        }
        if item == nil {
            // 没有配置，获取速度最快的配置
            item = getFastOne()
        }
        return item
    }

    func getFastOne(excluding currentUUID: String? = nil) -> ProfileEntity? {
        do {
            return try dbReader.read { db in
                let speed = ProfileEntity.Columns.speed
                var candidates = ProfileEntity.all()
                if let currentUUID {
                    candidates = candidates.filter(ProfileEntity.Columns.uuid != currentUUID)
                }
                if let fastest = try candidates.filter(speed >= 0).order(speed.asc).fetchOne(db) { return fastest }
                if currentUUID != nil { return try candidates.order(sql: "RANDOM()").fetchOne(db) }
                return try candidates.order(ProfileEntity.Columns.sort.asc).fetchOne(db)
            }
        } catch {
            logger.error("ProfileStore.getFastOne error: \(error)")
            return nil
        }
    }

    func getGroupProfiles(subid: String) -> [ProfileEntity] {
        do {
            return try dbReader.read { db in
                var query = ProfileEntity.all()
                query = query.filter(ProfileEntity.Columns.subid == subid)
                return try query.fetchAll(db)
            }
        } catch {
            logger.error("ProfileStore.getGroupProfiles error: \(error)")
            return []
        }
    }

    // MARK: - Update

    @discardableResult
    func updateProfile(oldDto: ProfileEntity, newDto: ProfileEntity) -> Bool {
        do {
            try dbWriter.write { db in
                var updatedDto = newDto
                updatedDto.trimFields()
                updatedDto.uuid = oldDto.uuid
                updatedDto.speed = oldDto.speed
                updatedDto.totalUp = oldDto.totalUp
                updatedDto.totalDown = oldDto.totalDown
                updatedDto.todayUp = oldDto.todayUp
                updatedDto.todayDown = oldDto.todayDown
                updatedDto.lastUpdate = oldDto.lastUpdate
                updatedDto.coreType = oldDto.coreType
                try updatedDto.update(db)
            }
            return true
        } catch {
            logger.error("ProfileStore.updateProfile error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateDownloadSpeed(uuid: String, speed: Int) -> Bool {
        do {
            _ = try dbWriter.write { db in
                try ProfileEntity
                    .filter(ProfileEntity.Columns.uuid == uuid)
                    .updateAll(db, [ProfileEntity.Columns.downloadSpeed.set(to: speed)])
            }
            return true
        } catch {
            logger.error("ProfileStore.updateDownloadSpeed error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateSpeed(uuid: String, speed: Int) -> Bool {
        do {
            _ = try dbWriter.write { db in
                try ProfileEntity
                    .filter(ProfileEntity.Columns.uuid == uuid)
                    .updateAll(db, [ProfileEntity.Columns.speed.set(to: speed)])
            }
            return true
        } catch {
            logger.error("ProfileStore.updateSpeed error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateServerIp(uuid: String, serverIp: String) -> Bool {
        do {
            _ = try dbWriter.write { db in
                try ProfileEntity
                    .filter(ProfileEntity.Columns.uuid == uuid)
                    .updateAll(db, [ProfileEntity.Columns.serverIp.set(to: serverIp)])
            }
            return true
        } catch {
            logger.error("ProfileStore.updateServerIp error: \(error)")
            return false
        }
    }

    @discardableResult
    func updatePinnedCert(uuid: String, pin: String) -> Bool {
        do {
            _ = try dbWriter.write { db in
                try ProfileEntity
                    .filter(ProfileEntity.Columns.uuid == uuid)
                    .updateAll(db, [ProfileEntity.Columns.pinnedPeerCertSha256.set(to: pin)])
            }
            return true
        } catch {
            logger.error("ProfileStore.updatePinnedCert error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateServerRegion(uuid: String, serverRegion: String) -> Bool {
        do {
            _ = try dbWriter.write { db in
                try ProfileEntity
                    .filter(ProfileEntity.Columns.uuid == uuid)
                    .updateAll(db, [ProfileEntity.Columns.serverRegion.set(to: serverRegion)])
            }
            return true
        } catch {
            logger.error("ProfileStore.updateServerRegion error: \(error)")
            return false
        }
    }

    @discardableResult
    func updateSortOrder(_ entities: [ProfileEntity]) -> Bool {
        do {
            try dbWriter.write { db in
                for (index, var entity) in entities.enumerated() {
                    entity.sort = index
                    try entity.update(db, columns: [ProfileEntity.Columns.sort])
                }
            }
            return true
        } catch {
            logger.error("ProfileStore.updateSortOrder error: \(error)")
            return false
        }
    }
    
    /// 更新 `profile` 表中指定 `uuid` 的统计数据
    func updateStat(uuid: String, up: Int, down: Int, lastUpdate: Date) throws {
        let sql = """
        UPDATE profile
        SET
            todayUp   = todayUp + ?,
            todayDown = todayDown + ?,
            totalUp   = totalUp + ?,
            totalDown = totalDown + ?,
            lastUpdate = ?
        WHERE uuid = ?
        """
        do {
            let dbWriter = AppDatabase.shared.dbWriter
            try dbWriter.write { db in
                try db.execute(
                    sql: sql,
                    arguments: [up, down, up, down, lastUpdate, uuid]
                )
                // 同时按天记一份, 给概览页的历史流量图用
                try TrafficHistoryStore.add(db: db, profileUuid: uuid, up: up, down: down, at: lastUpdate)
            }
        } catch {
            logger.error("updateStat error: \(error)")
        }
    }

    /// 清空 `profile_stat` 表中指定 `uuid` 的今日数据
    /// 如果 `lastUpdate` 日期非今天，则将 `todayUp` 和 `todayDown` 清零，并更新 `lastUpdate` 为当前时间
    /// - Parameters:
    ///   - uuid: 唯一标识符
    func clearTodayData(uuid: String) throws {
        // 获取当前日期的开始时间（00:00:00）
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())

        // 先读取 lastUpdate
        let lastUpdate: Date? = try dbReader.read { db in
            let sql = "SELECT lastUpdate FROM profile WHERE uuid = ?"
            return try Date.fetchOne(db, sql: sql, arguments: [uuid])
        }

        guard let lastUpdate = lastUpdate else {
            // 如果未查询到记录，直接返回
            return
        }

        // 如果 `lastUpdate` 小于今日开始时间，表示非今天，需要清空今日数据
        if lastUpdate < todayStart {
            try dbWriter.write { db in
                try db.execute(
                    sql: """
                    UPDATE profile
                    SET todayUp = 0, todayDown = 0, lastUpdate = ?
                    WHERE uuid = ?
                    """,
                    arguments: [Date(), uuid]
                )
            }
        }
    }

    func getGroupedProfiles() -> [(String, [ProfileEntity])] {
        let profiles = ProfileStore.shared.fetchAll()
        let groups = SubscriptionStore.shared.fetchAll().reduce(into: [String: SubscriptionEntity]()) {
            dict, sub in dict[sub.uuid] = sub
        }
        var result: [String: [ProfileEntity]] = [:]

        for profile in profiles {
            if !profile.subid.isEmpty, let sub = groups[profile.subid] {
                result[sub.remark, default: []].append(profile)
            } else {
                result["", default: []].append(profile)
            }
        }

        return result.sorted { first, second -> Bool in
            if first.key.isEmpty { return true }
            if second.key.isEmpty { return false }
            return first.key < second.key
        }
    }
}
