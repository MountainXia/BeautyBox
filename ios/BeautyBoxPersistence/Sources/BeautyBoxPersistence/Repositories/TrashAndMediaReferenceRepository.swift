import Foundation
import GRDB

/// 回收站顶层列表条目（仅展示顶层删除对象：产品 / 单删实物 / 妆容，不包含随父产品连带隐藏的 `cascade_with_product` 子件）。
public enum TrashEntryKind: String, Hashable, Sendable {
    case product
    case productItem = "product_item"
    case look
}

public struct TrashEntry: Hashable, Sendable {
    public let id: String
    public let kind: TrashEntryKind
    public let title: String
    public let deletedAt: String
    public let trashExpiresAt: String
    public let deleteBatchId: String
    public let cascadedChildCount: Int
}

public struct TrashPurgeSummary: Equatable, Sendable {
    public let purgedProductCount: Int
    public let purgedItemCount: Int
    public let purgedLookCount: Int
    public let enqueuedMediaCleanupTasks: [PendingMediaCleanupTask]
}

/// 7 天本地回收站与媒体引用归零数据库契约（不执行真实磁盘文件删除，仅维护跨表引用计数与待清理队列）。
public protocol TrashAndMediaReferenceRepository: Sendable {
    func softDeleteProductItem(id: String, nowISO: String, batchId: String?) throws -> String
    func softDeleteNewestBlankProductItem(productId: String, nowISO: String) throws -> String?
    func softDeleteProduct(id: String, nowISO: String, batchId: String?) throws -> String
    func softDeleteLook(id: String, nowISO: String, batchId: String?) throws -> String

    func listTopLevelTrashedEntries() throws -> [TrashEntry]

    @discardableResult
    func restoreProduct(id: String, nowISO: String) throws -> Int
    func restoreProductItem(id: String, restoreTrashedParent: Bool, nowISO: String) throws
    func restoreLook(id: String, nowISO: String) throws

    func countAssetReferences(assetId: String) throws -> Int
    func fetchPendingMediaCleanupTasks() throws -> [PendingMediaCleanupTask]

    func permanentPurgeProductItem(id: String) throws
    func permanentPurgeProduct(id: String, nowISO: String) throws -> [PendingMediaCleanupTask]
    func permanentPurgeLook(id: String, nowISO: String) throws -> [PendingMediaCleanupTask]
    func purgeExpiredTrash(nowISO: String) throws -> TrashPurgeSummary
}

public final class GRDBTrashRepository: TrashAndMediaReferenceRepository, Sendable {
    public static let pendingMediaCleanupKey = "pending_media_cleanup_queue"
    public static let trashRetentionDays = 7

    private let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) {
        self.database = database
    }

    // MARK: - 软删除（7天有效期 + 批次隔离）

    public func softDeleteProductItem(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601(),
        batchId: String? = nil
    ) throws -> String {
        try database.write { db in
            try Self.moveItemToTrash(in: db, id: id, nowISO: nowISO, batchId: batchId)
        }
    }

    /// 快捷减量的判断与软删除共用事务，避免在选件之后写入的资料或引用被忽略。
    public func softDeleteNewestBlankProductItem(
        productId: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> String? {
        try database.write { db in
            let id = try String.fetchOne(db, sql: """
                SELECT i.id FROM product_items i
                JOIN products p ON p.id = i.product_id
                WHERE i.product_id = ? AND p.deleted_at IS NULL AND p.archived_at IS NULL
                  AND i.deleted_at IS NULL AND i.archived_at IS NULL AND i.lifecycle_status = 'unrecorded'
                  AND i.acquire_channel IS NULL AND i.purchase_price_minor IS NULL AND i.purchase_date IS NULL
                  AND i.remaining_percent IS NULL AND i.lifecycle_note IS NULL AND i.last_used_at IS NULL
                  AND i.manufacture_date IS NULL AND i.unopened_shelf_months IS NULL
                  AND i.packaging_exp_date IS NULL AND i.opened_date IS NULL AND i.pao_months IS NULL
                  AND i.computed_expiry_date IS NULL AND i.confirmed_expiry_date IS NULL
                  AND i.expiry_confirmed_at IS NULL AND i.confirmed_input_fingerprint IS NULL AND i.finished_at IS NULL
                  AND i.lens_eye_side IS NULL AND i.lens_power IS NULL AND i.batch_code IS NULL
                  AND i.migration_legacy_status IS NULL AND i.migration_review_status IS NULL AND i.migration_audit_json IS NULL
                  AND NOT EXISTS (SELECT 1 FROM look_product_items l WHERE l.product_item_id = i.id)
                  AND NOT EXISTS (SELECT 1 FROM product_usage_logs u WHERE u.product_item_id = i.id)
                  AND NOT EXISTS (SELECT 1 FROM routine_step_products s WHERE s.product_item_id = i.id)
                  AND NOT EXISTS (SELECT 1 FROM routine_log_items r WHERE r.product_item_id = i.id)
                ORDER BY i.created_at DESC, i.rowid DESC
                LIMIT 1;
                """, arguments: [productId])
            guard let id else { return nil }
            _ = try Self.moveItemToTrash(in: db, id: id, nowISO: nowISO, batchId: nil)
            return id
        }
    }

    private static func moveItemToTrash(in db: Database, id: String, nowISO: String, batchId: String?) throws -> String {
        let expiresAt = try BeautyBoxMigrator.addingDaysISO8601(nowISO, days: trashRetentionDays)
        let batch = batchId ?? "batch-\(UUID().uuidString.lowercased())"
        try db.execute(
            sql: """
            UPDATE product_items
            SET deleted_at = ?, trash_expires_at = ?, trash_scope = 'direct',
                deleted_by_parent_id = NULL, delete_batch_id = ?, updated_at = ?
            WHERE id = ? AND deleted_at IS NULL;
            """,
            arguments: [nowISO, expiresAt, batch, nowISO, id]
        )
        if db.changesCount != 1 {
            if try ProductItemRecord.fetchOne(db, key: id) != nil {
                throw PersistenceError.alreadyInTrash(entity: "product_items", id: id)
            }
            throw PersistenceError.recordNotFound(entity: "product_items", id: id)
        }
        return batch
    }

    public func softDeleteProduct(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601(),
        batchId: String? = nil
    ) throws -> String {
        let expiresAt = try BeautyBoxMigrator.addingDaysISO8601(nowISO, days: Self.trashRetentionDays)
        let batch = batchId ?? "batch-\(UUID().uuidString.lowercased())"

        return try database.write { db in
            try db.execute(
                sql: """
                UPDATE products
                SET deleted_at = ?, trash_expires_at = ?, trash_scope = 'direct',
                    delete_batch_id = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL;
                """,
                arguments: [nowISO, expiresAt, batch, nowISO, id]
            )
            if db.changesCount != 1 {
                if try ProductRecord.fetchOne(db, sql: "SELECT * FROM products WHERE id = ?;", arguments: [id]) != nil {
                    throw PersistenceError.alreadyInTrash(entity: "products", id: id)
                }
                throw PersistenceError.recordNotFound(entity: "products", id: id)
            }

            // 严格仅级联隐藏当前活跃子件（deleted_at IS NULL），保留此前已被单独直删的 direct 子件批次
            try db.execute(
                sql: """
                UPDATE product_items
                SET deleted_at = ?, trash_expires_at = ?, trash_scope = 'cascade_with_product',
                    deleted_by_parent_id = ?, delete_batch_id = ?, updated_at = ?
                WHERE product_id = ? AND deleted_at IS NULL;
                """,
                arguments: [nowISO, expiresAt, id, batch, nowISO, id]
            )
            return batch
        }
    }

    public func softDeleteLook(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601(),
        batchId: String? = nil
    ) throws -> String {
        let expiresAt = try BeautyBoxMigrator.addingDaysISO8601(nowISO, days: Self.trashRetentionDays)
        let batch = batchId ?? "batch-\(UUID().uuidString.lowercased())"

        return try database.write { db in
            try db.execute(
                sql: """
                UPDATE looks
                SET deleted_at = ?, trash_expires_at = ?, trash_scope = 'direct',
                    delete_batch_id = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL;
                """,
                arguments: [nowISO, expiresAt, batch, nowISO, id]
            )
            if db.changesCount != 1 {
                if try LookRecord.fetchOne(db, sql: "SELECT * FROM looks WHERE id = ?;", arguments: [id]) != nil {
                    throw PersistenceError.alreadyInTrash(entity: "looks", id: id)
                }
                throw PersistenceError.recordNotFound(entity: "looks", id: id)
            }
            return batch
        }
    }

    // MARK: - 回收站视图与批次隔离恢复

    public func listTopLevelTrashedEntries() throws -> [TrashEntry] {
        try database.read { db in
            var entries: [TrashEntry] = []

            let prodRows = try Row.fetchAll(
                db,
                sql: """
                SELECT p.id, p.name, p.deleted_at, p.trash_expires_at, p.delete_batch_id,
                       (SELECT COUNT(*) FROM product_items pi
                        WHERE pi.product_id = p.id
                          AND pi.trash_scope = 'cascade_with_product'
                          AND pi.delete_batch_id = p.delete_batch_id) AS child_count
                FROM products p
                WHERE p.deleted_at IS NOT NULL;
                """
            )
            for row in prodRows {
                entries.append(TrashEntry(
                    id: row["id"],
                    kind: .product,
                    title: row["name"],
                    deletedAt: row["deleted_at"],
                    trashExpiresAt: row["trash_expires_at"],
                    deleteBatchId: row["delete_batch_id"],
                    cascadedChildCount: row["child_count"]
                ))
            }

            let directItemRows = try Row.fetchAll(
                db,
                sql: """
                SELECT pi.id, COALESCE(p.name, pi.id) AS title, pi.deleted_at, pi.trash_expires_at, pi.delete_batch_id
                FROM product_items pi
                LEFT JOIN products p ON p.id = pi.product_id
                WHERE pi.deleted_at IS NOT NULL AND pi.trash_scope = 'direct';
                """
            )
            for row in directItemRows {
                entries.append(TrashEntry(
                    id: row["id"],
                    kind: .productItem,
                    title: row["title"],
                    deletedAt: row["deleted_at"],
                    trashExpiresAt: row["trash_expires_at"],
                    deleteBatchId: row["delete_batch_id"],
                    cascadedChildCount: 0
                ))
            }

            let lookRows = try Row.fetchAll(
                db,
                sql: """
                SELECT id, name, deleted_at, trash_expires_at, delete_batch_id
                FROM looks
                WHERE deleted_at IS NOT NULL;
                """
            )
            for row in lookRows {
                entries.append(TrashEntry(
                    id: row["id"],
                    kind: .look,
                    title: row["name"],
                    deletedAt: row["deleted_at"],
                    trashExpiresAt: row["trash_expires_at"],
                    deleteBatchId: row["delete_batch_id"],
                    cascadedChildCount: 0
                ))
            }

            return entries.sorted { $0.deletedAt > $1.deletedAt }
        }
    }

    @discardableResult
    public func restoreProduct(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> Int {
        try database.write { db in
            try Self.restoreProduct(in: db, id: id, nowISO: nowISO)
        }
    }

    private static func restoreProduct(in db: Database, id: String, nowISO: String) throws -> Int {
        guard let batchId = try String.fetchOne(
            db,
            sql: "SELECT delete_batch_id FROM products WHERE id = ? AND deleted_at IS NOT NULL;",
            arguments: [id]
        ) else {
            throw PersistenceError.notInTrash(entity: "products", id: id)
        }

        try db.execute(
            sql: """
            UPDATE products
            SET deleted_at = NULL, trash_expires_at = NULL, trash_scope = NULL,
                delete_batch_id = NULL, updated_at = ?
            WHERE id = ?;
            """,
            arguments: [nowISO, id]
        )

        // 严格仅恢复同批次 cascade_with_product 子件，绝不复活更早直删的子件
        try db.execute(
            sql: """
            UPDATE product_items
            SET deleted_at = NULL, trash_expires_at = NULL, trash_scope = NULL,
                deleted_by_parent_id = NULL, delete_batch_id = NULL, updated_at = ?
            WHERE product_id = ?
              AND trash_scope = 'cascade_with_product'
              AND deleted_by_parent_id = ?
              AND delete_batch_id = ?;
            """,
            arguments: [nowISO, id, id, batchId]
        )
        return db.changesCount
    }

    public func restoreProductItem(
        id: String,
        restoreTrashedParent: Bool = false,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws {
        try database.write { db in
            try Self.restoreProductItem(in: db, id: id, restoreTrashedParent: restoreTrashedParent, nowISO: nowISO)
        }
    }

    private static func restoreProductItem(in db: Database, id: String, restoreTrashedParent: Bool, nowISO: String) throws {
        guard let row = try Row.fetchOne(
            db,
            sql: """
            SELECT pi.product_id, p.id AS existing_parent_id, p.deleted_at AS parent_deleted_at,
                   p.trash_expires_at AS parent_expires_at
            FROM product_items pi
            LEFT JOIN products p ON p.id = pi.product_id
            WHERE pi.id = ? AND pi.deleted_at IS NOT NULL;
            """,
            arguments: [id]
        ) else {
            throw PersistenceError.notInTrash(entity: "product_items", id: id)
        }

        let productId: String = row["product_id"]
        let existingParentId: String? = row["existing_parent_id"]
        let parentDeletedAt: String? = row["parent_deleted_at"]

        guard existingParentId != nil else {
            throw PersistenceError.cannotRestoreOrphanItem(itemId: id, parentProductId: productId)
        }

        if parentDeletedAt != nil {
            guard restoreTrashedParent else {
                throw PersistenceError.parentInTrashRequiresConfirmation(itemId: id, parentProductId: productId)
            }
            guard let expires: String = row["parent_expires_at"], expires > nowISO else {
                throw PersistenceError.trashEntryExpired
            }
            // 仅恢复父产品自身（绝不自动复活该产品名下其他已删子件）
            try db.execute(
                sql: """
                UPDATE products
                SET deleted_at = NULL, trash_expires_at = NULL, trash_scope = NULL,
                    delete_batch_id = NULL, updated_at = ?
                WHERE id = ?;
                """,
                arguments: [nowISO, productId]
            )
        }

        try db.execute(
            sql: """
            UPDATE product_items
            SET deleted_at = NULL, trash_expires_at = NULL, trash_scope = NULL,
                deleted_by_parent_id = NULL, delete_batch_id = NULL, updated_at = ?
            WHERE id = ?;
            """,
            arguments: [nowISO, id]
        )
    }

    public func restoreLook(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws {
        try database.write { db in
            try Self.restoreLook(in: db, id: id, nowISO: nowISO)
        }
    }

    private static func restoreLook(in db: Database, id: String, nowISO: String) throws {
        try db.execute(
            sql: """
            UPDATE looks
            SET deleted_at = NULL, trash_expires_at = NULL, trash_scope = NULL,
                delete_batch_id = NULL, updated_at = ?
            WHERE id = ? AND deleted_at IS NOT NULL;
            """,
            arguments: [nowISO, id]
        )
        if db.changesCount != 1 {
            throw PersistenceError.notInTrash(entity: "looks", id: id)
        }
    }

    public func restoreBatch(_ entries: [TrashEntry], restoreTrashedParents: Bool = false,
                             nowISO: String = BeautyBoxMigrator.utcNowISO8601()) throws {
        try database.write { db in
            let entries = Set(entries)
            for entry in entries {
                try Self.requireCurrent(entry, in: db)
                guard entry.trashExpiresAt > nowISO else { throw PersistenceError.trashEntryExpired }
            }
            for entry in entries where entry.kind == .product {
                _ = try Self.restoreProduct(in: db, id: entry.id, nowISO: nowISO)
            }
            for entry in entries where entry.kind != .product {
                switch entry.kind {
                case .product: break
                case .productItem:
                    try Self.restoreProductItem(in: db, id: entry.id, restoreTrashedParent: restoreTrashedParents, nowISO: nowISO)
                case .look:
                    try Self.restoreLook(in: db, id: entry.id, nowISO: nowISO)
                }
            }
        }
    }

    /// 确认后只清除所见删除批次。先处理独立实物，再处理包含子件的主档。
    public func purgeBatch(_ entries: [TrashEntry], nowISO: String = BeautyBoxMigrator.utcNowISO8601()) throws {
        try database.write { db in
            let entries = Set(entries)
            for entry in entries { try Self.requireCurrent(entry, in: db) }
            for entry in entries where entry.kind == .productItem { try Self.purgeProductItem(in: db, itemId: entry.id) }
            for entry in entries where entry.kind == .product { _ = try Self.purgeProduct(in: db, productId: entry.id, nowISO: nowISO) }
            for entry in entries where entry.kind == .look { _ = try Self.purgeLook(in: db, lookId: entry.id, nowISO: nowISO) }
        }
    }

    private static func requireCurrent(_ entry: TrashEntry, in db: Database) throws {
        let table: String
        switch entry.kind {
        case .product: table = "products"
        case .productItem: table = "product_items"
        case .look: table = "looks"
        }
        guard try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM \(table) WHERE id = ? AND deleted_at = ? AND delete_batch_id = ? AND trash_expires_at = ?);
            """, arguments: [entry.id, entry.deletedAt, entry.deleteBatchId, entry.trashExpiresAt]) == true else {
            throw PersistenceError.trashEntryChanged
        }
    }

    // MARK: - 彻底删除安全管线与媒体引用计数归零队列

    public func countAssetReferences(assetId: String) throws -> Int {
        try database.read { db in
            try Self.countAssetReferences(in: db, assetId: assetId)
        }
    }

    public func fetchPendingMediaCleanupTasks() throws -> [PendingMediaCleanupTask] {
        try database.read { db in
            try Self.loadCleanupQueue(in: db)
        }
    }

    public func permanentPurgeProductItem(id: String) throws {
        try database.write { db in
            try Self.purgeProductItem(in: db, itemId: id)
        }
    }

    public func permanentPurgeProduct(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> [PendingMediaCleanupTask] {
        try database.write { db in
            try Self.purgeProduct(in: db, productId: id, nowISO: nowISO)
        }
    }

    public func permanentPurgeLook(
        id: String,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> [PendingMediaCleanupTask] {
        try database.write { db in
            try Self.purgeLook(in: db, lookId: id, nowISO: nowISO)
        }
    }

    public func purgeExpiredTrash(
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> TrashPurgeSummary {
        try database.write { db in
            var productCount = 0
            var itemCount = 0
            var lookCount = 0
            var enqueuedTasks: [PendingMediaCleanupTask] = []

            let expiredProductIds = try String.fetchAll(
                db,
                sql: "SELECT id FROM products WHERE deleted_at IS NOT NULL AND trash_expires_at <= ?;",
                arguments: [nowISO]
            )
            for pid in expiredProductIds {
                let tasks = try Self.purgeProduct(in: db, productId: pid, nowISO: nowISO)
                enqueuedTasks.append(contentsOf: tasks)
                productCount += 1
            }

            let expiredItemIds = try String.fetchAll(
                db,
                sql: "SELECT id FROM product_items WHERE deleted_at IS NOT NULL AND trash_expires_at <= ?;",
                arguments: [nowISO]
            )
            for iid in expiredItemIds {
                try Self.purgeProductItem(in: db, itemId: iid)
                itemCount += 1
            }

            let expiredLookIds = try String.fetchAll(
                db,
                sql: "SELECT id FROM looks WHERE deleted_at IS NOT NULL AND trash_expires_at <= ?;",
                arguments: [nowISO]
            )
            for lid in expiredLookIds {
                let tasks = try Self.purgeLook(in: db, lookId: lid, nowISO: nowISO)
                enqueuedTasks.append(contentsOf: tasks)
                lookCount += 1
            }

            return TrashPurgeSummary(
                purgedProductCount: productCount,
                purgedItemCount: itemCount,
                purgedLookCount: lookCount,
                enqueuedMediaCleanupTasks: enqueuedTasks
            )
        }
    }

    /// 测试或上层复合事务可调用的测试安全钩子：支持在同一事务中验证异常回滚后不产生幽灵清理任务。
    package static func purgeProduct(
        in db: Database,
        productId: String,
        nowISO: String,
        beforeCommitHook: (() throws -> Void)? = nil
    ) throws -> [PendingMediaCleanupTask] {
        let candidateAssets = try String.fetchAll(
            db,
            sql: "SELECT asset_id FROM product_photos WHERE product_id = ?;",
            arguments: [productId]
        )
        let itemIds = try String.fetchAll(
            db,
            sql: "SELECT id FROM product_items WHERE product_id = ?;",
            arguments: [productId]
        )
        for itemId in itemIds {
            try purgeProductItem(in: db, itemId: itemId)
        }
        try db.execute(sql: "DELETE FROM product_photos WHERE product_id = ?;", arguments: [productId])
        try db.execute(sql: "DELETE FROM product_lens_profiles WHERE product_id = ?;", arguments: [productId])
        try db.execute(sql: "DELETE FROM products WHERE id = ?;", arguments: [productId])

        let newlyQueued = try enqueueUnreferencedAssets(in: db, assetIds: Set(candidateAssets), nowISO: nowISO)
        if let beforeCommitHook {
            try beforeCommitHook()
        }
        return newlyQueued
    }

    private static func purgeProductItem(in db: Database, itemId: String) throws {
        // 先删除 ON DELETE RESTRICT 的打卡流水，再删单件（look_product_items / routine_* 自动 SET NULL 保留快照）
        try db.execute(sql: "DELETE FROM product_usage_logs WHERE product_item_id = ?;", arguments: [itemId])
        try db.execute(sql: "DELETE FROM product_items WHERE id = ?;", arguments: [itemId])
    }

    private static func purgeLook(
        in db: Database,
        lookId: String,
        nowISO: String
    ) throws -> [PendingMediaCleanupTask] {
        var candidates: Set<String> = []
        if let coverId = try String.fetchOne(db, sql: "SELECT cover_asset_id FROM looks WHERE id = ?;", arguments: [lookId]) {
            candidates.insert(coverId)
        }
        for assetId in try String.fetchAll(db, sql: "SELECT asset_id FROM look_photos WHERE look_id = ?;", arguments: [lookId]) {
            candidates.insert(assetId)
        }
        for assetId in try String.fetchAll(db, sql: "SELECT asset_id FROM wear_reviews WHERE look_id = ? AND asset_id IS NOT NULL;", arguments: [lookId]) {
            candidates.insert(assetId)
        }

        try db.execute(sql: "DELETE FROM wear_reviews WHERE look_id = ?;", arguments: [lookId])
        try db.execute(sql: "DELETE FROM look_photos WHERE look_id = ?;", arguments: [lookId])
        try db.execute(sql: "DELETE FROM look_product_items WHERE look_id = ?;", arguments: [lookId])
        try db.execute(sql: "DELETE FROM looks WHERE id = ?;", arguments: [lookId])

        return try enqueueUnreferencedAssets(in: db, assetIds: candidates, nowISO: nowISO)
    }

    private static func countAssetReferences(in db: Database, assetId: String) throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
            SELECT
                (SELECT COUNT(*) FROM product_photos WHERE asset_id = ?) +
                (SELECT COUNT(*) FROM look_photos WHERE asset_id = ?) +
                (SELECT COUNT(*) FROM wear_reviews WHERE asset_id = ?) +
                (SELECT COUNT(*) FROM skin_diary_photos WHERE asset_id = ?) +
                (SELECT COUNT(*) FROM looks WHERE cover_asset_id = ?) AS total_refs;
            """,
            arguments: [assetId, assetId, assetId, assetId, assetId]
        ) ?? 0
    }

    static func enqueueUnreferencedAssets(
        in db: Database,
        assetIds: Set<String>,
        nowISO: String
    ) throws -> [PendingMediaCleanupTask] {
        var queue = try loadCleanupQueue(in: db)
        var existingIds = Set(queue.map(\.assetId))
        var newlyAdded: [PendingMediaCleanupTask] = []

        for assetId in assetIds.sorted() where !assetId.isEmpty {
            let refCount = try countAssetReferences(in: db, assetId: assetId)
            guard refCount == 0 else { continue }
            guard let asset = try MediaAssetRecord.fetchOne(
                db,
                sql: "SELECT * FROM media_assets WHERE id = ?;",
                arguments: [assetId]
            ) else {
                continue
            }

            try db.execute(sql: "DELETE FROM media_assets WHERE id = ?;", arguments: [assetId])
            if !existingIds.contains(assetId) {
                let task = PendingMediaCleanupTask(
                    assetId: asset.id,
                    relativePath: asset.relativePath,
                    thumbnailPath: asset.thumbnailPath,
                    status: "pending",
                    retryCount: 0,
                    lastError: nil,
                    enqueuedAt: nowISO
                )
                queue.append(task)
                newlyAdded.append(task)
                existingIds.insert(assetId)
            }
        }

        if !newlyAdded.isEmpty {
            try saveCleanupQueue(in: db, queue: queue, nowISO: nowISO)
        }
        return newlyAdded
    }

    static func loadCleanupQueue(in db: Database) throws -> [PendingMediaCleanupTask] {
        guard let valueJson = try String.fetchOne(
            db,
            sql: "SELECT value_json FROM app_settings WHERE key = ?;",
            arguments: [pendingMediaCleanupKey]
        ),
              let data = valueJson.data(using: .utf8)
        else {
            return []
        }
        return try JSONDecoder().decode([PendingMediaCleanupTask].self, from: data)
    }

    static func saveCleanupQueue(
        in db: Database,
        queue: [PendingMediaCleanupTask],
        nowISO: String
    ) throws {
        let data = try JSONEncoder().encode(queue)
        let jsonString = String(data: data, encoding: .utf8) ?? "[]"
        try db.execute(
            sql: """
            INSERT INTO app_settings (key, value_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at;
            """,
            arguments: [pendingMediaCleanupKey, jsonString, nowISO]
        )
    }
}
