import Foundation
import BeautyBoxCore
@testable import BeautyBoxPersistence
import GRDB
import Testing

@Suite("Looks 妆容记录、四项选填评分与不可变历史产品快照测试")
struct LookSnapshotTests {
    private let d = { (iso: String) -> PureDate in try! PureDate(isoString: iso) }

    @Test func sharingExcludesPrivateLookAndProductFieldsEvenWithEverySwitchOn() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let today = d("2026-11-27")
        let cost = try MoneyAmount(minorUnits: 12345, currency: .cny)
        let item = try ProductItem(id: "share-item", productId: "share-product", purchasePrice: cost)
        _ = try GRDBProductRepository(database: db).createProduct(
            .init(id: item.productId, brandName: "Public Brand", categoryId: "cat-seed-l3_mk_lip_stick",
                  editedName: "Public Product", shade: "Coral", notesPrivate: "PRIVATE PRODUCT NOTE"),
            firstItem: .init(item: item, acquireChannel: "PRIVATE CHANNEL"), today: today
        )
        let entry = try GRDBLookRepository(database: db).createLook(
            .init(name: "Public Name", lookDate: today, ratings: try LookRatings(selfRating: 4, wearRating: 3),
                  tags: ["PRIVATE TAG"], notesPrivate: "PRIVATE LOOK NOTE", linkedItems: [.init(productItemId: item.id)])
        )
        let all = LookShareFields(rawValue: .max)
        let draft = LookShareCard(entry: entry, kind: .look, fields: all)
        let serialized = String(decoding: try JSONEncoder().encode(draft), as: UTF8.self)
        #expect(serialized.contains("Public Product"))
        #expect(serialized.contains("Coral"))
        #expect(!serialized.contains("PRIVATE"))
        #expect(!serialized.contains("12345"))
        #expect(!serialized.contains("category"))
        #expect(draft.rating == 4)
        let hidden = LookShareCard(entry: entry, kind: .products, fields: [])
        #expect(hidden.lookName == nil)
        #expect(hidden.date == nil)
        #expect(hidden.rating == nil)
        #expect(hidden.products.isEmpty)
        try db.write { connection in
            try GRDBWearReviewRepository.insert(
                .init(lookID: entry.look.id, capturedAt: Date(timeIntervalSince1970: 0), timepoint: .custom,
                      customMinutes: 123, rating: 3, notes: "PRIVATE WEAR NOTE"),
                assetID: nil, in: connection, now: "2026-11-27T10:00:00Z"
            )
        }
        let wear = try #require(GRDBWearReviewRepository(database: db).list(lookID: entry.look.id).first)
        let wearHidden = LookShareCard(entry: entry, kind: .wear, fields: [.name], wear: wear)
        #expect(wearHidden.wearTime == nil)
        #expect(wearHidden.rating == nil)
        let wearSelected = LookShareCard(entry: entry, kind: .wear, fields: [.wearTime, .rating], wear: wear)
        #expect(wearSelected.wearTime == "123 分钟")
        #expect(wearSelected.rating == 3)
        #expect(!String(decoding: try JSONEncoder().encode(wearSelected), as: UTF8.self).contains("PRIVATE"))
    }

    @Test("妆容基本信息编辑保留主照、细节照、耗时和历史实物快照")
    func detailsEditPreservesIndependentLookData() throws {
        let migration = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [migration])
        let looks = GRDBLookRepository(database: db)
        let now = "2026-11-27T10:00:00Z"
        let today = d("2026-11-27")
        let productID = "details-edit-product"
        let item = try ProductItem(id: "details-edit-item", productId: productID)
        _ = try GRDBProductRepository(database: db).createProduct(
            CreateProductInput(id: productID, categoryId: "cat-seed-l3_mk_lip_stick"),
            firstItem: CreateProductItemInput(item: item), today: today, nowISO: now
        )
        try db.write { conn in
            for (id, hash) in [("details-main", "a"), ("details-photo", "b")] {
                try MediaAssetRecord(id: id, relativePath: "Media/\(id).jpg", mimeType: "image/jpeg",
                                     byteSize: 1, sha256: String(repeating: hash, count: 64),
                                     createdAt: now, updatedAt: now).insert(conn)
            }
        }
        let initial = try looks.createLook(CreateLookInput(
            id: "look-details", name: "初始标题", lookDate: today, startedAt: now, finishedAt: "2026-11-27T10:10:00Z",
            durationMinutes: 10, durationSource: "manual", coverAssetId: "details-main",
            linkedItems: [LookItemLinkInput(productItemId: item.id)]
        ))
        try db.write { conn in
            try conn.execute(sql: """
                INSERT INTO look_photos (id, look_id, asset_id, photo_role, created_at)
                VALUES ('detail-ref', 'look-details', 'details-photo', 'detail', ?);
                """, arguments: [now])
        }

        let input = UpdateLookInput(name: "更新标题", lookDate: today, style: "清透通勤",
                                    ratings: try LookRatings(wearRating: 4), tags: ["周末"],
                                    notesPrivate: "私人笔记", preserveTimingAndCover: true)
        let saved = try looks.updateLook(id: initial.look.id, input: input)
        #expect(saved.look.name == "更新标题")
        #expect(saved.look.style == "清透通勤")
        #expect(saved.look.wearRating == 4)
        #expect(saved.look.selfRating == nil)
        #expect(saved.look.notesPrivate == "私人笔记")
        #expect(saved.tags == ["周末"])
        #expect(saved.linkedItems == initial.linkedItems)
        #expect(saved.look.coverAssetId == initial.look.coverAssetId)
        #expect(saved.look.startedAt == initial.look.startedAt)
        #expect(saved.look.finishedAt == initial.look.finishedAt)
        #expect(saved.look.durationMinutes == 10)
        #expect(saved.look.durationSource == "manual")
        let detail = try db.read { conn in
            try String.fetchOne(conn, sql: "SELECT asset_id FROM look_photos WHERE id = 'detail-ref';")
        }
        #expect(detail == "details-photo")
        _ = try GRDBTrashRepository(database: db).softDeleteLook(id: initial.look.id)
        #expect(throws: PersistenceError.alreadyInTrash(entity: "looks", id: initial.look.id)) {
            _ = try looks.updateLook(id: initial.look.id, input: input)
        }
    }

    @Test("四项评分真 NULL 语义与范围拦截、关联美瞳左右眼快照与多表失败回滚")
    func lookRatingsAndAtomicSnapshotCreation() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let prodRepo = GRDBProductRepository(database: db)
        let itemRepo = GRDBProductItemRepository(database: db)
        let lookRepo = GRDBLookRepository(database: db)
        let today = d("2026-11-27")

        // 非法评分必须拦截（允许 nil，拒绝 0 或 6）
        #expect(throws: PersistenceError.invalidLookRating(field: "self_rating", value: 0)) {
            _ = try LookRatings(selfRating: 0)
        }
        #expect(throws: PersistenceError.invalidLookRating(field: "wear_rating", value: 6)) {
            _ = try LookRatings(wearRating: 6)
        }

        // 创建粉底 + 美瞳左/右眼单盒
        let foundation = try prodRepo.createProduct(
            CreateProductInput(
                id: "p-found",
                brandName: "Zelens",
                categoryId: "cat-seed-l3_mk_base_foundation",
                shade: "Youth #Cameo",
                spec: ProductSpec(value: Decimal(30), unit: .ml)
            ),
            nowISO: "2026-11-27T10:00:00Z"
        )
        let foundationBottle = try itemRepo.createItem(
            CreateProductItemInput(
                item: try ProductItem(id: "i-found-1", productId: foundation.product.id, lifecycleStatus: .inUse, remainingPercent: 80)
            ),
            today: today,
            nowISO: "2026-11-27T10:01:00Z"
        )

        let lens = try prodRepo.createProduct(
            CreateProductInput(
                id: "p-olens",
                brandName: "Olens",
                categoryId: "cat-seed-l2_ln_cosmetic",
                editedName: "Olens Scandi Gray",
                lensProfile: ProductLensProfile(replacementCycle: .daily, packPieceCount: 10)
            ),
            nowISO: "2026-11-27T10:02:00Z"
        )
        let leftBox = try itemRepo.createItem(
            CreateProductItemInput(
                item: try ProductItem(id: "i-lens-l", productId: lens.product.id, lifecycleStatus: .inUse, remainingPercent: 90, lensEyeSide: .left, lensPower: "-2.50")
            ),
            today: today,
            nowISO: "2026-11-27T10:03:00Z"
        )
        let rightBox = try itemRepo.createItem(
            CreateProductItemInput(
                item: try ProductItem(id: "i-lens-r", productId: lens.product.id, lifecycleStatus: .inUse, remainingPercent: 90, lensEyeSide: .right, lensPower: "-3.00")
            ),
            today: today,
            nowISO: "2026-11-27T10:03:00Z"
        )

        // 事务回滚校验：关联第二条不存在的实物，整个 looks 主记录也不得写入
        #expect(throws: PersistenceError.recordNotFound(entity: "product_items", id: "missing-item-id")) {
            _ = try lookRepo.createLook(
                CreateLookInput(
                    id: "look-should-rollback",
                    name: "回滚测试妆容",
                    lookDate: today,
                    linkedItems: [
                        LookItemLinkInput(productItemId: foundationBottle.id, stepKey: "base", stepOrder: 1),
                        LookItemLinkInput(productItemId: "missing-item-id", stepKey: "eye", stepOrder: 2),
                    ]
                ),
                nowISO: "2026-11-27T10:04:00Z"
            )
        }
        #expect(try lookRepo.fetchLook(id: "look-should-rollback") == nil)

        // 正常新建含部分 NULL 评分 + 3 件关联实物的妆容
        let created = try lookRepo.createLook(
            CreateLookInput(
                id: "look-date-night",
                name: "冬日通勤清透妆",
                lookDate: today,
                style: "清透伪素颜",
                scene: "通勤",
                durationMinutes: 18,
                ratings: try LookRatings(selfRating: 5, coordinationRating: nil, colorRating: 4, wearRating: nil),
                tags: ["早八", "冬日持妆"],
                notesPrivate: "鼻翼稍微定妆即可",
                linkedItems: [
                    LookItemLinkInput(productItemId: foundationBottle.id, stepKey: "base", stepOrder: 1),
                    LookItemLinkInput(productItemId: leftBox.id, stepKey: "lens_left", stepOrder: 2),
                    LookItemLinkInput(productItemId: rightBox.id, stepKey: "lens_right", stepOrder: 3),
                ]
            ),
            nowISO: "2026-11-27T10:05:00Z"
        )

        #expect(created.look.selfRating == 5)
        #expect(created.look.coordinationRating == nil)
        #expect(created.look.colorRating == 4)
        #expect(created.look.wearRating == nil)
        #expect(created.tags == ["早八", "冬日持妆"])
        #expect(created.linkedItems.count == 3)

        let baseSnap = created.linkedItems[0]
        #expect(baseSnap.productNameSnapshot == "Zelens 粉底液 Youth #Cameo")
        #expect(baseSnap.brandNameSnapshot == "Zelens")
        #expect(baseSnap.shadeSnapshot == "Youth #Cameo")
        #expect(baseSnap.categorySnapshot == "彩妆/底妆/粉底液")
        #expect(baseSnap.specSnapshot == "30ml")

        #expect(created.linkedItems[1].specSnapshot == "-2.50 (左眼)")
        #expect(created.linkedItems[2].specSnapshot == "-3.00 (右眼)")
    }

    @Test("产品改名/再编辑/软删及彻删后，历史妆容快照不可变且重开库仍然可读")
    func snapshotImmutabilityAcrossProductMutationsAndPurge() throws {
        let (dir, dbPath) = try TestSupport.makeTempSQLitePath(prefix: "look_snap_persist")
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try BeautyBoxDatabase.openV1(atPath: dbPath, databaseDirectory: TestSupport.databaseDirectoryURL)
        let prodRepo = GRDBProductRepository(database: db)
        let itemRepo = GRDBProductItemRepository(database: db)
        let lookRepo = GRDBLookRepository(database: db)
        let trashRepo = GRDBTrashRepository(database: db)
        let today = d("2026-11-27")

        let ct = try prodRepo.createProduct(
            CreateProductInput(
                id: "p-ct",
                brandName: "Charlotte Tilbury",
                categoryId: "cat-seed-l3_mk_base_foundation",
                editedName: "CT 轻盈无暇粉底",
                shade: "2 Fair",
                spec: ProductSpec(value: Decimal(30), unit: .ml)
            ),
            nowISO: "2026-11-27T10:00:00Z"
        )
        let ctItem = try itemRepo.createItem(
            CreateProductItemInput(
                item: try ProductItem(id: "i-ct-1", productId: ct.product.id, lifecycleStatus: .inUse, remainingPercent: 60)
            ),
            today: today,
            nowISO: "2026-11-27T10:01:00Z"
        )

        let look = try lookRepo.createLook(
            CreateLookInput(
                id: "look-imm",
                name: "约会氛围妆",
                lookDate: today,
                ratings: try LookRatings(selfRating: 5),
                linkedItems: [LookItemLinkInput(productItemId: ctItem.id, stepKey: "base", stepOrder: 1)]
            ),
            nowISO: "2026-11-27T10:02:00Z"
        )
        #expect(look.linkedItems.first?.productNameSnapshot == "CT 轻盈无暇粉底")

        // 1. 修改产品主档名称、色号与规格，以及再编辑妆容文案（不改 linkedItems）-> 历史快照不得被刷新
        _ = try prodRepo.updateProduct(
            id: ct.product.id,
            input: UpdateProductInput(
                brandName: "CT Updated",
                categoryId: "cat-seed-l3_mk_base_foundation",
                editedName: "新版改名后粉底",
                shade: "9 Deep",
                spec: ProductSpec(value: Decimal(50), unit: .ml)
            ),
            nowISO: "2026-11-27T10:03:00Z"
        )
        let editedLook = try lookRepo.updateLook(
            id: look.look.id,
            input: UpdateLookInput(
                name: "约会氛围妆（更新心得）",
                lookDate: today,
                style: "温柔千金",
                ratings: try LookRatings(selfRating: 5, wearRating: 4),
                replaceLinkedItems: nil
            ),
            nowISO: "2026-11-27T10:04:00Z"
        )
        #expect(editedLook.linkedItems.first?.productNameSnapshot == "CT 轻盈无暇粉底")
        #expect(editedLook.linkedItems.first?.brandNameSnapshot == "Charlotte Tilbury")
        #expect(editedLook.linkedItems.first?.shadeSnapshot == "2 Fair")
        #expect(editedLook.linkedItems.first?.specSnapshot == "30ml")

        // 2. 产品软删除进回收站期间 + 彻底删除物理销毁产品之后，重开数据库仍完整读取历史快照
        _ = try trashRepo.softDeleteProduct(id: ct.product.id, nowISO: "2026-11-27T10:05:00Z")
        _ = try trashRepo.permanentPurgeProduct(id: ct.product.id, nowISO: "2026-11-27T10:06:00Z")

        let reopenedDb = try BeautyBoxDatabase.openV1(atPath: dbPath, databaseDirectory: TestSupport.databaseDirectoryURL)
        let reopenedLookRepo = GRDBLookRepository(database: reopenedDb)
        let persisted = try reopenedLookRepo.fetchLook(id: look.look.id)
        #expect(persisted?.look.name == "约会氛围妆（更新心得）")
        #expect(persisted?.look.wearRating == 4)
        #expect(persisted?.linkedItems.count == 1)
        #expect(persisted?.linkedItems[0].productItemId == nil) // 外键自动 SET NULL
        #expect(persisted?.linkedItems[0].productNameSnapshot == "CT 轻盈无暇粉底")
        #expect(persisted?.linkedItems[0].brandNameSnapshot == "Charlotte Tilbury")
        #expect(persisted?.linkedItems[0].specSnapshot == "30ml")

        let fresh = try prodRepo.createProduct(
            CreateProductInput(id: "p-pair", categoryId: "cat-seed-l2_ln_cosmetic",
                               lensProfile: ProductLensProfile(replacementCycle: .daily))
        )
        let left = try ProductItem(id: "l-pair", productId: fresh.product.id, lensEyeSide: .left, lensPower: "-2.50")
        let right = try ProductItem(id: "r-pair", productId: fresh.product.id, lensEyeSide: .right, lensPower: "-3.25")
        let finished = try ProductItem(id: "finished-pair", productId: fresh.product.id,
                                       lifecycleStatus: .finished, remainingPercent: 0)
        _ = try itemRepo.createItemsBatch([left, right, finished].map { CreateProductItemInput(item: $0) }, today: today)
        let updated = try reopenedLookRepo.updateLook(
            id: look.look.id,
            input: UpdateLookInput(name: "配对妆容", lookDate: today,
                                   itemChanges: LookItemChanges(addedItemIDs: [left.id, left.id, right.id], removedSnapshotIDs: []))
        )
        #expect(updated.linkedItems.first == persisted?.linkedItems.first)
        #expect(updated.linkedItems.compactMap(\.productItemId) == [left.id, right.id])
        #expect(updated.linkedItems.dropFirst().map(\.specSnapshot) == ["-2.50 (左眼)", "-3.25 (右眼)"])
        let oldSnapshot = try #require(updated.linkedItems.first)
        #expect(throws: PersistenceError.cannotLinkUnavailableItem(itemId: finished.id)) {
            _ = try reopenedLookRepo.updateLook(
                id: look.look.id,
                input: UpdateLookInput(name: "应回滚", lookDate: today,
                                       itemChanges: LookItemChanges(addedItemIDs: [finished.id], removedSnapshotIDs: [oldSnapshot.id]))
            )
        }
        #expect(try reopenedLookRepo.fetchLook(id: look.look.id) == updated)
        let removed = try reopenedLookRepo.updateLook(
            id: look.look.id,
            input: UpdateLookInput(name: updated.look.name, lookDate: today,
                                   itemChanges: LookItemChanges(addedItemIDs: [], removedSnapshotIDs: [oldSnapshot.id]))
        )
        #expect(removed.linkedItems == Array(updated.linkedItems.dropFirst()))

        // 软删的实物不可关联进新妆容
        let trashedProd = try prodRepo.createProduct(
            CreateProductInput(id: "p-trash", brandName: "MAC", categoryId: "cat-seed-l3_mk_base_foundation"),
            nowISO: "2026-11-27T10:07:00Z"
        )
        let trashedItem = try itemRepo.createItem(
            CreateProductItemInput(item: try ProductItem(id: "i-trash", productId: trashedProd.product.id)),
            today: today,
            nowISO: "2026-11-27T10:07:00Z"
        )
        _ = try trashRepo.softDeleteProductItem(id: trashedItem.id, nowISO: "2026-11-27T10:08:00Z")
        #expect(throws: PersistenceError.cannotLinkTrashedItem(itemId: trashedItem.id)) {
            _ = try lookRepo.createLook(
                CreateLookInput(
                    id: "look-link-trashed",
                    name: "非法关联",
                    lookDate: today,
                    linkedItems: [LookItemLinkInput(productItemId: trashedItem.id)]
                ),
                nowISO: "2026-11-27T10:09:00Z"
            )
        }
    }
}
