//
//  SubscriptionStore.swift
//  V2rayU
//
//  Created by yanue on 2025/11/11.
//

import Foundation
import GRDB

/// 封装 SubscriptionEntity 的数据库操作
struct SubscriptionStore: StoreProtocol {
    typealias Entity = SubscriptionEntity

    static let shared = SubscriptionStore()

    // 协议要求的属性
    let dbReader: DatabaseReader
    let dbWriter: DatabaseWriter

    init(database: AppDatabase = .shared) {
        dbReader = database.reader
        dbWriter = database.dbWriter
    }

    // MARK: - Sort
    @discardableResult
    func updateSortOrder(_ entities: [Entity]) -> Bool {
        do {
            try dbWriter.write { db in
                for (index, var entity) in entities.enumerated() {
                    entity.sort = index
                    try entity.update(db, columns: [Entity.Columns.sort])
                }
            }
            return true
        } catch {
            logger.error("SubscriptionStore.updateSortOrder error: \(error)")
            return false
        }
    }
}
