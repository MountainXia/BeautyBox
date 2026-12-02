import Foundation
import BeautyBoxCore
import BeautyBoxPersistence
import GRDB
import Testing

@Suite("7天回收站批次隔离、UUID无并档恢复、期限清理与媒体引用安全测试")
struct TrashAndMediaReferenceTests {
    private let d = { (iso: String) -> PureDate in try! PureDate(isoString: iso) }

    @Test("批量恢复保持事务一致性，过期及旧批次确认不可用")
    func batchTrashOperationsCheckTheSelectedBatches() throws {
        let migration = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [migration])
        let products = GRDBProductRepository(database: db)
        let items = GRDBProductItemRepository(database: db)
        let looks = GRDBLookRepository(database: db)
        let trash = GRDBTrashRepository(database: db)
        let date = d("2026-11-27")
        let now = "2026-11-27T10:00:00Z"
        _ = try products.createProduct(.init(id: "batch-product", categoryId: "cat-seed-l3_mk_lip_stick"))
        let held = try ProductItem(id: "batch-held", productId: "batch-product")
        let direct = try ProductItem(id: "batch-direct", productId: "batch-product")
        _ = try items.createItemsBatch([.init(item: held), .init(item: direct)], today: date)
        _ = try looks.createLook(.init(id: "batch-look", name: "测试妆容", lookDate: date))
        _ = try trash.softDeleteProductItem(id: direct.id, nowISO: now)
        _ = try trash.softDeleteProduct(id: held.productId, nowISO: now)
        _ = try trash.softDeleteLook(id: "batch-look", nowISO: now)
        let entries = try trash.listTopLevelTrashedEntries()
        #expect(entries.count == 3)
        let look = try #require(entries.first(where: { $0.kind == .look }))
        let child = try #require(entries.first(where: { $0.kind == .productItem }))
        #expect(throws: PersistenceError.parentInTrashRequiresConfirmation(itemId: direct.id, parentProductId: held.productId)) {
            try trash.restoreBatch([look, child], nowISO: now)
        }
        #expect(try trash.listTopLevelTrashedEntries().count == 3)
        #expect(throws: PersistenceError.trashEntryExpired) {
            try trash.restoreBatch([look], nowISO: "2026-12-04T10:00:00Z")
        }
        try trash.restoreBatch(entries, nowISO: now)
        #expect(try items.listItems(productId: held.productId).count == 2)
        #expect(try trash.listTopLevelTrashedEntries().isEmpty)

        _ = try trash.softDeleteLook(id: look.id, nowISO: now)
        #expect(throws: PersistenceError.trashEntryChanged) { try trash.purgeBatch([look], nowISO: now) }
        let current = try trash.listTopLevelTrashedEntries()
        #expect(current.count == 1)
        try trash.purgeBatch(current, nowISO: now)
        #expect(try looks.fetchLook(id: look.id) == nil)
    }

    @Test("快捷减量只移动最新的空白实物，保护既有资料与历史关联")
    func quickReductionOnlyMovesNewestBlankItem() throws {
        let migrations = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [migrations])
        let products = GRDBProductRepository(database: db)
        let items = GRDBProductItemRepository(database: db)
        let looks = GRDBLookRepository(database: db)
        let trash = GRDBTrashRepository(database: db)
        let today = d("2026-11-27")
        let product = try products.createProduct(CreateProductInput(id: "p-reduce", categoryId: "cat-seed-l3_mk_lip_stick"))
        let id = product.product.id
        let zero = try MoneyCalculator.parse(decimalString: "0", currencyCode: "CNY")
        let fixtures = try [
            ProductItem(id: "blank-first", productId: id),
            ProductItem(id: "blank-last", productId: id),
            ProductItem(id: "dated", productId: id, manufactureDate: today),
            ProductItem(id: "priced-zero", productId: id, purchasePrice: zero),
            ProductItem(id: "used", productId: id, lifecycleStatus: .inUse, openedDate: today),
            ProductItem(id: "look-linked", productId: id),
            ProductItem(id: "usage-linked", productId: id),
            ProductItem(id: "routine-step-linked", productId: id),
            ProductItem(id: "routine-log-linked", productId: id)
        ]
        let now = "2026-11-27T10:00:00Z"
        let original = try items.createItemsBatch(
            fixtures.map { CreateProductItemInput(item: $0) }, today: today, nowISO: now
        )
        let look = try looks.createLook(CreateLookInput(
            id: "look-reduce", name: "测试妆容", lookDate: today, linkedItems: [LookItemLinkInput(productItemId: "look-linked")]
        ))
        try db.write { conn in
            try conn.execute(sql: """
                INSERT INTO product_usage_logs (id, product_item_id, used_at, created_at, updated_at)
                VALUES ('test-usage', 'usage-linked', ?, ?, ?);
                """, arguments: [now, now, now])
            try conn.execute(sql: """
                INSERT INTO routines (id, name, period_type, created_at, updated_at)
                VALUES ('test-routine', '测试日常', 'morning', ?, ?);
                INSERT INTO routine_steps (id, routine_id, name, created_at, updated_at)
                VALUES ('test-step', 'test-routine', '测试步骤', ?, ?);
                INSERT INTO routine_step_products (id, routine_step_id, product_item_id, product_name_snapshot)
                VALUES ('test-step-product', 'test-step', 'routine-step-linked', '测试产品');
                INSERT INTO routine_logs (id, routine_id, performed_at)
                VALUES ('test-routine-log', 'test-routine', ?);
                INSERT INTO routine_log_items (id, routine_log_id, product_item_id, product_name_snapshot)
                VALUES ('test-log-product', 'test-routine-log', 'routine-log-linked', '测试产品');
                """, arguments: [now, now, now, now, now])
        }

        #expect(try trash.softDeleteNewestBlankProductItem(productId: id, nowISO: now) == "blank-last")
        let moved = try #require(try items.fetchItem(id: "blank-last"))
        #expect(moved.trashScope == "direct")
        #expect(moved.trashExpiresAt == "2026-12-04T10:00:00Z")
        #expect(try trash.softDeleteNewestBlankProductItem(productId: id, nowISO: now) == "blank-first")
        #expect(try trash.softDeleteNewestBlankProductItem(productId: id, nowISO: now) == nil)
        #expect(try items.listItems(productId: id) == Array(original.dropFirst(2)))
        #expect(try products.fetchProduct(id: id)?.activeItemCount == 7)

        _ = try trash.softDeleteProductItem(id: "look-linked", nowISO: now)
        #expect(try looks.fetchLook(id: look.look.id)?.linkedItems == look.linkedItems)
        try trash.restoreProductItem(id: "look-linked", restoreTrashedParent: false, nowISO: now)
        #expect(try items.fetchItem(id: "look-linked")?.deletedAt == nil)
    }

    @Test("父子删除批次隔离、原UUID恢复不合并、孤儿恢复拦截与7天到期边界")
    func trashBatchIsolationUuidPreservationAndExpiryBoundary() throws {
        let (dir, dbPath) = try TestSupport.makeTempSQLitePath(prefix: "trash_isolation")
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try BeautyBoxDatabase.openV1(atPath: dbPath, databaseDirectory: TestSupport.databaseDirectoryURL)
        let prodRepo = GRDBProductRepository(database: db)
        let itemRepo = GRDBProductItemRepository(database: db)
        let trashRepo = GRDBTrashRepository(database: db)
        let today = d("2026-11-27")

        let origProd = try prodRepo.createProduct(
            CreateProductInput(id: "uuid-orig-prod", brandName: "NARS", categoryId: "cat-seed-l2_mk_blush", editedName: "NARS 腮红", shade: "Orgasm"),
            nowISO: "2026-11-20T00:00:00Z"
        )
        // 用户后续又新建了一款同名同品牌同色号产品，恢复旧产品时绝不可自动合并
        _ = try prodRepo.createProduct(
            CreateProductInput(id: "uuid-dup-prod", brandName: "NARS", categoryId: "cat-seed-l2_mk_blush", editedName: "NARS 腮红", shade: "Orgasm"),
            nowISO: "2026-11-20T00:05:00Z"
        )

        let itemA = try itemRepo.createItem(
            CreateProductItemInput(item: try ProductItem(id: "uuid-item-a", productId: origProd.product.id, lifecycleStatus: .inUse, remainingPercent: 50)),
            today: today,
            nowISO: "2026-11-20T00:01:00Z"
        )
        let itemB = try itemRepo.createItem(
            CreateProductItemInput(item: try ProductItem(id: "uuid-item-b", productId: origProd.product.id, lifecycleStatus: .unopened, remainingPercent: 100)),
            today: today,
            nowISO: "2026-11-20T00:02:00Z"
        )

        // 1. 先单删 itemA（direct），再删整款 origProd（连带隐藏 itemB，cascade_with_product）
        let batchA = try trashRepo.softDeleteProductItem(id: itemA.id, nowISO: "2026-11-20T10:00:00Z", batchId: "batch-direct-a")
        let batchP = try trashRepo.softDeleteProduct(id: origProd.product.id, nowISO: "2026-11-21T10:00:00Z", batchId: "batch-parent-p")

        let recA = try #require(try itemRepo.fetchItem(id: itemA.id))
        let recB = try #require(try itemRepo.fetchItem(id: itemB.id))
        #expect(recA.trashScope == "direct")
        #expect(recA.deletedByParentId == nil)
        #expect(recA.deleteBatchId == batchA)
        #expect(recA.trashExpiresAt == "2026-11-27T10:00:00Z")

        #expect(recB.trashScope == "cascade_with_product")
        #expect(recB.deletedByParentId == origProd.product.id)
        #expect(recB.deleteBatchId == batchP)
        #expect(recB.trashExpiresAt == "2026-11-28T10:00:00Z")

        // 顶层回收站列表仅呈现 origProd（含1件级联子件计数）和单删的 itemA，不铺出级联 itemB
        let topEntries = try trashRepo.listTopLevelTrashedEntries()
        #expect(Set(topEntries.map(\.id)) == Set([origProd.product.id, itemA.id]))
        let prodEntry = try #require(topEntries.first(where: { $0.id == origProd.product.id }))
        #expect(prodEntry.cascadedChildCount == 1)

        // 2. 尝试未确认连带父恢复而直接单恢复 itemB 应被拦截
        #expect(throws: PersistenceError.parentInTrashRequiresConfirmation(itemId: itemB.id, parentProductId: origProd.product.id)) {
            try trashRepo.restoreProductItem(id: itemB.id, restoreTrashedParent: false, nowISO: "2026-11-22T10:00:00Z")
        }

        // 3. 恢复整款产品：仅恢复同批次 itemB，绝不误复活更早单删的 itemA；保留原 UUID 且不与 dup-prod 合并
        let restoredChildren = try trashRepo.restoreProduct(id: origProd.product.id, nowISO: "2026-11-22T10:00:00Z")
        #expect(restoredChildren == 1)
        #expect(try itemRepo.fetchItem(id: itemA.id)?.deletedAt != nil) // itemA 仍安稳在回收站
        #expect(try itemRepo.fetchItem(id: itemB.id)?.deletedAt == nil)
        let activeSameName = try prodRepo.listActiveProducts().filter { $0.product.name == "NARS 腮红" }
        #expect(Set(activeSameName.map(\.product.id)) == Set(["uuid-orig-prod", "uuid-dup-prod"]))

        // 4. 7 天到期边界：2026-11-27T09:59:59Z（未满7天）不清理；2026-11-27T10:00:00Z 仅清理满7天的 itemA
        let beforeExpiry = try trashRepo.purgeExpiredTrash(nowISO: "2026-11-27T09:59:59Z")
        #expect(beforeExpiry.purgedItemCount == 0)
        #expect(try itemRepo.fetchItem(id: itemA.id) != nil)

        let atExpiry = try trashRepo.purgeExpiredTrash(nowISO: "2026-11-27T10:00:00Z")
        #expect(atExpiry.purgedItemCount == 1)
        #expect(try itemRepo.fetchItem(id: itemA.id) == nil)

        // 5. 妆容软删除进回收站顶层列表并原 UUID 恢复
        let lookRepo = GRDBLookRepository(database: db)
        let look = try lookRepo.createLook(CreateLookInput(id: "uuid-look-1", name: "假日蜜桃妆", lookDate: today), nowISO: "2026-11-28T00:00:00Z")
        _ = try trashRepo.softDeleteLook(id: look.look.id, nowISO: "2026-11-28T00:10:00Z", batchId: "batch-look-1")
        #expect(try trashRepo.listTopLevelTrashedEntries().contains(where: { $0.id == look.look.id && $0.kind == .look }))
        try trashRepo.restoreLook(id: look.look.id, nowISO: "2026-11-28T00:20:00Z")
        #expect(try lookRepo.fetchLook(id: look.look.id)?.look.deletedAt == nil)

        // 6. 父级再删后确认连同恢复父产品：仅恢复 itemB（同父未再有其他已删子件）
        _ = try trashRepo.softDeleteProduct(id: origProd.product.id, nowISO: "2026-11-28T00:00:00Z", batchId: "batch-p2")
        try trashRepo.restoreProductItem(id: itemB.id, restoreTrashedParent: true, nowISO: "2026-11-28T01:00:00Z")
        let reopened = try BeautyBoxDatabase.openV1(atPath: dbPath, databaseDirectory: TestSupport.databaseDirectoryURL)
        let reopenedProd = try GRDBProductRepository(database: reopened).fetchProduct(id: origProd.product.id)
        #expect(reopenedProd != nil)
        #expect(reopenedProd?.totalItemCount == 1)
    }

    @Test("媒体跨表引用归零计数、清理队列生成、多表事务失败回滚与 Python 队列兼容性")
    func mediaReferenceCountingRollbackAndPythonCleanupQueueParity() throws {
        let (dir, dbPath) = try TestSupport.makeTempSQLitePath(prefix: "trash_media_ref")
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try BeautyBoxDatabase.openV1(atPath: dbPath, databaseDirectory: TestSupport.databaseDirectoryURL)
        let prodRepo = GRDBProductRepository(database: db)
        let lookRepo = GRDBLookRepository(database: db)
        let trashRepo = GRDBTrashRepository(database: db)
        let now = "2026-11-27T10:00:00Z"

        let p1 = try prodRepo.createProduct(CreateProductInput(id: "p-media-1", brandName: "SUQQU", categoryId: "cat-seed-l3_mk_base_foundation"), nowISO: now)
        let p2 = try prodRepo.createProduct(CreateProductInput(id: "p-media-2", brandName: "SUQQU", categoryId: "cat-seed-l3_mk_base_foundation"), nowISO: now)
        let look = try lookRepo.createLook(CreateLookInput(id: "look-media-1", name: "测试妆容", lookDate: d("2026-11-27"), coverAssetId: nil), nowISO: now)

        // 注册两张沙盒照片资源：shared-asset 被 p1、p2、look 共同引用；solo-asset 仅被 p1 引用
        try db.write { conn in
            try MediaAssetRecord(
                id: "shared-asset",
                relativePath: "Media/shared.jpg",
                thumbnailPath: "Thumbs/shared.jpg",
                mimeType: "image/jpeg",
                byteSize: 2048,
                sha256: String(repeating: "a", count: 64),
                createdAt: now,
                updatedAt: now
            ).insert(conn)
            try MediaAssetRecord(
                id: "solo-asset",
                relativePath: "Media/solo.jpg",
                thumbnailPath: "Thumbs/solo.jpg",
                mimeType: "image/jpeg",
                byteSize: 1024,
                sha256: String(repeating: "b", count: 64),
                createdAt: now,
                updatedAt: now
            ).insert(conn)

            try conn.execute(
                sql: "INSERT INTO product_photos (id, product_id, asset_id, sort_order, is_cover, created_at) VALUES ('pp1', ?, 'shared-asset', 0, 1, ?);",
                arguments: [p1.product.id, now]
            )
            try conn.execute(
                sql: "INSERT INTO product_photos (id, product_id, asset_id, sort_order, is_cover, created_at) VALUES ('pp2', ?, 'solo-asset', 1, 0, ?);",
                arguments: [p1.product.id, now]
            )
            try conn.execute(
                sql: "INSERT INTO product_photos (id, product_id, asset_id, sort_order, is_cover, created_at) VALUES ('pp3', ?, 'shared-asset', 0, 1, ?);",
                arguments: [p2.product.id, now]
            )
            try conn.execute(
                sql: "INSERT INTO look_photos (id, look_id, asset_id, photo_role, sort_order, created_at) VALUES ('lp1', ?, 'shared-asset', 'main', 0, ?);",
                arguments: [look.look.id, now]
            )
        }

        #expect(try trashRepo.countAssetReferences(assetId: "shared-asset") == 3)
        #expect(try trashRepo.countAssetReferences(assetId: "solo-asset") == 1)

        // 1. 软删 p1 到回收站期间，绝不清理任何图片引用或入队待删任务
        _ = try trashRepo.softDeleteProduct(id: p1.product.id, nowISO: now)
        #expect(try trashRepo.fetchPendingMediaCleanupTasks().isEmpty)

        // 2. 模拟彻底删除 p1 在提交前异常崩溃 -> 整笔事务回滚，p1 与 solo-asset 均完好无损，绝不产生幽灵清理任务
        struct SimulatedFailure: Error {}
        do {
            try db.write { conn in
                _ = try GRDBTrashRepository.purgeProduct(in: conn, productId: p1.product.id, nowISO: now) {
                    throw SimulatedFailure()
                }
            }
            Issue.record("Should have rolled back")
        } catch is SimulatedFailure {
            // expected rollback
        }
        #expect(try prodRepo.fetchProduct(id: p1.product.id) != nil)
        #expect(try trashRepo.countAssetReferences(assetId: "solo-asset") == 1)
        #expect(try trashRepo.fetchPendingMediaCleanupTasks().isEmpty)

        // 3. 正式彻底删除 p1：solo-asset 引用归零入队；shared-asset 仍有 p2 + look 引用（总数 2），严禁清理
        let tasksAfterP1 = try trashRepo.permanentPurgeProduct(id: p1.product.id, nowISO: now)
        #expect(tasksAfterP1.map(\.assetId) == ["solo-asset"])
        #expect(try trashRepo.countAssetReferences(assetId: "shared-asset") == 2)

        // 4. 彻底删除 p2（shared-asset 仍有 look 引用，计数 1 -> 仍不清）
        let tasksAfterP2 = try trashRepo.permanentPurgeProduct(id: p2.product.id, nowISO: now)
        #expect(tasksAfterP2.isEmpty)
        #expect(try trashRepo.countAssetReferences(assetId: "shared-asset") == 1)

        // 5. 彻底删除 look：shared-asset 引用归零并进入待清理队列
        let tasksAfterLook = try trashRepo.permanentPurgeLook(id: look.look.id, nowISO: now)
        #expect(tasksAfterLook.map(\.assetId) == ["shared-asset"])
        #expect(try trashRepo.countAssetReferences(assetId: "shared-asset") == 0)

        let queue = try trashRepo.fetchPendingMediaCleanupTasks()
        #expect(queue.map(\.assetId) == ["solo-asset", "shared-asset"])

        // 6. 验证 Python beautybox_db.get_pending_media_cleanup_tasks 可无缝读取 Swift 写入的待清理队列
        let pyCheck = """
        import sys
        sys.path.insert(0, r'\(TestSupport.repoRootURL.path)/database/python')
        import beautybox_db
        conn = beautybox_db.connect_sqlite(r'\(dbPath)')
        tasks = beautybox_db.get_pending_media_cleanup_tasks(conn)
        assert [t['asset_id'] for t in tasks] == ['solo-asset', 'shared-asset'], tasks
        assert all(t['status'] == 'pending' and t['retry_count'] == 0 for t in tasks)
        conn.close()
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", "-B", "-c", pyCheck]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }
}
