import Foundation
import BeautyBoxCore
import BeautyBoxPersistence
import GRDB
import Testing

@Suite("Category/Brand/Product Repository 与美瞳主档触发器测试")
struct ProductRepositoryTests {
    @Test("147 分类树检索与一级父节点禁止直挂产品约束")
    func categoryQueriesAndDirectMountGuard() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let catRepo = GRDBCategoryRepository(database: db)
        let prodRepo = GRDBProductRepository(database: db)

        #expect(try catRepo.fetchAllActive().count == 147)
        #expect(try catRepo.fetchByLevel(.primary).count == 9)
        #expect(try catRepo.fetchByLevel(.secondary).count == 45)
        #expect(try catRepo.fetchByLevel(.leaf).count == 93)
        #expect(try catRepo.fetchDirectSelectable().count > 93) // 93 L3 + 若干可直选 L2

        let lensSearch = try catRepo.search(query: "美瞳")
        #expect(lensSearch.contains(where: { $0.id == "cat-seed-l2_ln_cosmetic" }))

        // 尝试向一级分类 cat-seed-l1_makeup 直接建档应被拒绝
        #expect(throws: PersistenceError.categoryDisallowsDirectProduct(categoryId: "cat-seed-l1_makeup", categoryName: "彩妆")) {
            _ = try prodRepo.createProduct(
                CreateProductInput(brandName: "Zelens", categoryId: "cat-seed-l1_makeup"),
                nowISO: "2026-11-27T10:00:00Z"
            )
        }
    }

    @Test("品牌归一化去重、Product CRUD 与 is_custom_name 更新保护")
    func brandDeduplicationAndProductCrud() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let brandRepo = GRDBBrandRepository(database: db)
        let prodRepo = GRDBProductRepository(database: db)

        // 品牌空格与大小写归一化去重
        let b1 = try brandRepo.findOrCreate(name: "  Zelens  ", nowISO: "2026-11-27T10:00:00Z")
        let b2 = try brandRepo.findOrCreate(name: "zelens", nowISO: "2026-11-27T10:01:00Z")
        #expect(b1.id == b2.id)
        #expect(try brandRepo.fetchAll().count == 1)

        // 1. 新建：未填自定义名称时由 ProductNameComposer 自动拼装，绝不拼接 spec
        let created = try prodRepo.createProduct(
            CreateProductInput(
                id: "prod-foundation-1",
                brandName: "Zelens",
                categoryId: "cat-seed-l3_mk_base_foundation",
                editedName: nil,
                shade: "Youth #Cameo",
                spec: ProductSpec(value: Decimal(string: "30")!, unit: .ml)
            ),
            nowISO: "2026-11-27T10:02:00Z"
        )
        #expect(created.product.name == "Zelens 粉底液 Youth #Cameo")
        #expect(created.product.isCustomName == false)
        #expect(created.product.spec?.value == Decimal(30))
        #expect(created.product.spec?.unit == .ml)

        // 2. 用户手工改名 -> 锁定 isCustomName = true
        let customRenamed = try prodRepo.updateProduct(
            id: created.product.id,
            input: UpdateProductInput(
                brandName: "Zelens",
                categoryId: "cat-seed-l3_mk_base_foundation",
                editedName: "我的本命养肤粉底",
                shade: "Youth #Cameo",
                spec: ProductSpec(value: Decimal(string: "30")!, unit: .ml)
            ),
            nowISO: "2026-11-27T10:03:00Z"
        )
        #expect(customRenamed.product.name == "我的本命养肤粉底")
        #expect(customRenamed.product.isCustomName == true)

        // 3. 修改色号但未改名称字段 -> 绝不覆盖已有自定义名称
        let afterShadeEdit = try prodRepo.updateProduct(
            id: created.product.id,
            input: UpdateProductInput(
                brandName: "Zelens",
                categoryId: "cat-seed-l3_mk_base_foundation",
                editedName: nil,
                shade: "Porcelain",
                spec: ProductSpec(value: Decimal(string: "30")!, unit: .ml)
            ),
            nowISO: "2026-11-27T10:04:00Z"
        )
        #expect(afterShadeEdit.product.name == "我的本命养肤粉底")
        #expect(afterShadeEdit.product.isCustomName == true)

        // 4. 列表查询与无引用安全删除
        #expect(try prodRepo.listActiveProducts().count == 1)
        try prodRepo.deleteProductIfUnreferenced(id: created.product.id)
        #expect(try prodRepo.fetchProduct(id: created.product.id) == nil)
    }

    @Test("美瞳主档周期绑定、周期过滤及 SQLite 触发器/外键强制拦截")
    func lensProfileAndDatabaseTriggers() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let prodRepo = GRDBProductRepository(database: db)

        // 非美瞳分类在 Swift 层拦截挂载美瞳档案
        #expect(throws: DomainError.lensProfileRequiresLensCategory(
            categoryId: "cat-seed-l3_mk_base_foundation",
            specialtyGroup: nil
        )) {
            _ = try prodRepo.createProduct(
                CreateProductInput(
                    id: "prod-non-lens",
                    brandName: "MAC",
                    categoryId: "cat-seed-l3_mk_base_foundation",
                    lensProfile: ProductLensProfile(replacementCycle: .daily)
                ),
                nowISO: "2026-11-27T10:05:00Z"
            )
        }

        // 先创建普通粉底产品，验证绕过 Swift 直接 SQL 插 product_lens_profiles 时仍被 SQLite 触发器拦截
        let nonLens = try prodRepo.createProduct(
            CreateProductInput(
                id: "prod-non-lens-ok",
                brandName: "MAC",
                categoryId: "cat-seed-l3_mk_base_foundation"
            ),
            nowISO: "2026-11-27T10:06:00Z"
        )
        do {
            try db.write { conn in
                try conn.execute(
                    sql: """
                    INSERT INTO product_lens_profiles (product_id, replacement_cycle_code, created_at, updated_at)
                    VALUES (?, 'daily', '2026-11-27T10:06:00Z', '2026-11-27T10:06:00Z');
                    """,
                    arguments: [nonLens.product.id]
                )
            }
            Issue.record("SQLite trigger trg_lens_profile_require_lens_category_insert should have aborted")
        } catch {
            // 触发器按预期拦截
        }

        // 正常创建美瞳 Product + 按 replacement_cycle_code 过滤查询
        let lensAgg = try prodRepo.createProduct(
            CreateProductInput(
                id: "prod-olens",
                brandName: "Olens",
                categoryId: "cat-seed-l2_ln_cosmetic",
                editedName: "Olens Scandi Gray 日抛",
                lensProfile: ProductLensProfile(
                    replacementCycle: .daily,
                    baseCurveMm: Decimal(string: "8.6")!,
                    diameterMm: Decimal(string: "14.2")!,
                    waterContentPercent: Decimal(48),
                    packPieceCount: 10,
                    colorPattern: "Scandi Gray"
                )
            ),
            nowISO: "2026-11-27T10:07:00Z"
        )
        #expect(lensAgg.product.lensProfile?.replacementCycle == .daily)
        #expect(lensAgg.product.lensProfile?.packPieceCount == 10)
        #expect(try prodRepo.listActiveProducts(lensCycle: .daily).map(\.product.id) == ["prod-olens"])
        #expect(try prodRepo.listActiveProducts(lensCycle: .monthly).isEmpty)

        // 已有美瞳档案时禁止通过 SQL 将产品分类改成非美瞳分类（trg_product_forbid_non_lens_with_profile）
        do {
            try db.write { conn in
                try conn.execute(
                    sql: "UPDATE products SET category_id = 'cat-seed-l3_mk_base_foundation' WHERE id = ?;",
                    arguments: [lensAgg.product.id]
                )
            }
            Issue.record("SQLite trigger trg_product_forbid_non_lens_with_profile should have aborted")
        } catch {
            // 触发器按预期拦截
        }
    }
}

@Suite("产品与实物的表单事务")
struct AtomicProductFormTests {
    let category = "cat-seed-l3_mk_base_foundation"

    @Test("首件冲突回滚主档和品牌，成功编辑后重开磁盘库")
    func createEditAndReopen() throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let today = try PureDate(isoString: "2026-11-30")
        do {
            let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
            let products = GRDBProductRepository(database: db)
            let item = try ProductItem(id: "item", productId: "p")
            let product = try products.createProduct(.init(id: "p", categoryId: category), firstItem: .init(item: item), today: today)
            #expect(product.activeItemCount == 1)
            let duplicate = try ProductItem(id: "item", productId: "other")
            #expect(throws: DatabaseError.self) {
                try products.createProduct(.init(id: "other", brandName: "Rollback", categoryId: category),
                                           firstItem: .init(item: duplicate), today: today)
            }
            #expect(try products.fetchProduct(id: "other") == nil)
            #expect(try GRDBBrandRepository(database: db).fetchAll().isEmpty)
            try db.write { connection in
                try connection.execute(sql: "UPDATE product_items SET last_used_at = ? WHERE id = ?",
                                       arguments: ["2026-11-30T08:20:30Z", "item"])
            }
            let changed = try ProductItem(id: "item", productId: "p", lastUsedAt: today, batchCode: "new")
            _ = try products.updateProduct(id: "p", input: .init(categoryId: category, editedName: "新名称"),
                                           item: changed, today: today)
        }
        let reopened = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        #expect(try GRDBProductRepository(database: reopened).listActiveProducts().first?.product.name == "新名称")
        let stored = try #require(GRDBProductItemRepository(database: reopened).listItems(productId: "p").first)
        #expect(stored.batchCode == "new")
        #expect(stored.lastUsedAt == "2026-11-30T08:20:30Z")
    }

    @Test("自定义单件规格使用现有字段新增、编辑和重开读回")
    func customSpecSurvivesEditsAndReopen() throws {
        let (directory, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = "item-spec"
        let initial = ProductSpec(value: 2, unit: .other, customUnit: " 瓶/套 ")
        let updated = ProductSpec(value: 3, unit: .other, customUnit: "片/盒")
        do {
            let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
            let products = GRDBProductRepository(database: db)
            let created = try products.createProduct(.init(id: id, categoryId: category, spec: initial))
            #expect(created.product.spec?.displayText == "2瓶/套")
            #expect(!created.product.name.contains("瓶/套"))
            _ = try products.updateProduct(id: id, input: .init(categoryId: category, spec: updated))
        }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let persisted = try GRDBProductRepository(database: db).fetchProduct(id: id)
        #expect(persisted?.product.spec == updated)
        #expect(persisted?.product.spec?.displayText == "3片/盒")
        #expect(persisted?.activeItemCount == 0)
    }

    @Test("表单原子保存原始效期输入，日期冲突回滚且重开仍保留原值")
    func expiryInputsSurviveReopen() throws {
        let (directory, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = try PureDate(isoString: "2026-11-30")
        let manufactured = try PureDate(isoString: "2026-10-01")
        let category = "cat-seed-l3_mk_base_foundation"
        do {
            let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
            let products = GRDBProductRepository(database: db)
            var item = try ProductItem(id: "expiry-item", productId: "expiry-product", lifecycleStatus: .inUse,
                                       manufactureDate: manufactured, unopenedShelfMonths: 12, openedDate: today, paoMonths: 3)
            _ = try products.createProduct(.init(id: "expiry-product", categoryId: category),
                                           firstItem: .init(item: item), today: today)
            item.openedDate = try PureDate(isoString: "2026-09-01")
            #expect(throws: DomainError.self) {
                try products.updateProduct(id: "expiry-product",
                                           input: .init(categoryId: category, editedName: "应回滚"),
                                           item: item, today: today)
            }
        }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let stored = try #require(try GRDBProductItemRepository(database: db).fetchItem(id: "expiry-item"))
        #expect(stored.manufactureDate == "2026-10-01")
        #expect(stored.openedDate == "2026-11-30")
        #expect(stored.unopenedShelfMonths == 12)
        #expect(stored.paoMonths == 3)
        #expect(stored.computedExpiryDate == "2027-02-28")
        #expect(try GRDBProductRepository(database: db).fetchProduct(id: "expiry-product")?.product.isCustomName == false)
    }

    @Test("调整主档周期后，其他美瞳盒的推算日期同步更新并保留回收站状态")
    func lensCycleRefreshesSiblingBox() throws {
        let today = try PureDate(isoString: "2026-11-30")
        let db = try BeautyBoxDatabase.openInMemory(migrations: [
            SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        ])
        let products = GRDBProductRepository(database: db)
        let items = GRDBProductItemRepository(database: db)
        let trash = GRDBTrashRepository(database: db)
        let lensCategory = "cat-seed-l2_ln_cosmetic"
        let first = try ProductItem(id: "first", productId: "p", lifecycleStatus: .inUse, openedDate: today)
        _ = try products.createProduct(.init(id: "p", categoryId: lensCategory,
                                             lensProfile: .init(replacementCycle: .monthly)),
                                       firstItem: .init(item: first), today: today)
        let second = try ProductItem(id: "second", productId: "p", lifecycleStatus: .inUse, openedDate: today)
        let original = try items.createItem(.init(item: second), today: today)
        _ = try trash.softDeleteProductItem(id: "second")
        _ = try products.updateProduct(id: "p", input: .init(categoryId: lensCategory,
                                                             lensProfile: .init(replacementCycle: .daily)),
                                       item: first, today: today)
        let sibling = try #require(try items.fetchItem(id: "second"))
        #expect(sibling.deletedAt != nil)
        #expect(sibling.computedExpiryDate != original.computedExpiryDate)
        #expect(try sibling.computedExpiryDate == items.fetchItem(id: "first")?.computedExpiryDate)
    }

    @Test("回收站实物拦截陈旧表单并回滚主档更新")
    func staleEditorCannotModifyTrash() throws {
        let today = try PureDate(isoString: "2026-11-30")
        let db = try BeautyBoxDatabase.openInMemory(migrations: [
            SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        ])
        let products = GRDBProductRepository(database: db)
        let trash = GRDBTrashRepository(database: db)
        let item = try ProductItem(id: "item", productId: "p")
        let original = try products.createProduct(.init(id: "p", categoryId: category), firstItem: .init(item: item), today: today)
        _ = try trash.softDeleteProductItem(id: "item")
        #expect(throws: PersistenceError.alreadyInTrash(entity: "product_items", id: "item")) {
            try products.updateProduct(id: "p", input: .init(categoryId: category, editedName: "不可提交"),
                                       item: item, today: today)
        }
        #expect(try products.fetchProduct(id: "p")?.product.name == original.product.name)
        #expect(try products.fetchProduct(id: "p")?.activeItemCount == 0)
        _ = try trash.softDeleteProduct(id: "p")
        #expect(throws: PersistenceError.alreadyInTrash(entity: "products", id: "p")) {
            try products.updateProduct(id: "p", input: .init(categoryId: category), item: item, today: today)
        }
        #expect(try products.listActiveProducts().isEmpty)
    }
}
