import Foundation
import BeautyBoxCore
import Testing
@testable import BeautyBoxPersistence

@Suite("日常记录与历史快照")
struct DailyRepositoryTests {
    @Test func routineExecutionPreservesStepAndProductSnapshots() throws {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let db = try BeautyBoxDatabase.openInMemory(migrations: [v1])
        let daily = GRDBRoutineRepository(database: db)
        let products = GRDBProductRepository(database: db)
        let today = try PureDate(isoString: "2026-11-27")
        let category = "cat-seed-l3_sk_sr_essence"
        let item = try ProductItem(id: "routine-serum", productId: "serum")
        _ = try products.createProduct(.init(id: "serum", categoryId: category, editedName: "原始精华"),
                                       firstItem: .init(item: item), today: today)
        #expect(throws: DailyRecordError.unavailableItem) {
            try daily.create(name: "应回滚", period: .morning, steps: [.init(name: "精华", itemIDs: ["missing"])])
        }
        #expect(try daily.templates().isEmpty)
        try daily.create(name: "晨间流程", period: .morning,
                         steps: [.init(name: "擦精华", itemIDs: [item.id]), .init(name: "保湿")])
        let template = try #require(try daily.templates().first)
        _ = try products.updateProduct(id: "serum", input: .init(categoryId: category, editedName: "改名后的精华"))
        try daily.record(routineID: template.id, on: Date(), completedStepIDs: [template.steps[0].id], notes: "局部保湿")
        let trash = GRDBTrashRepository(database: db)
        _ = try trash.softDeleteProductItem(id: item.id)
        try trash.permanentPurgeProductItem(id: item.id)
        let log = try #require(try daily.history().first)
        #expect(log.steps.map(\.name) == ["擦精华", "保湿"])
        #expect(log.steps.map(\.completed) == [true, false])
        #expect(log.steps[0].productNames == ["原始精华"])
        #expect(log.notes == "局部保湿")
    }

    @Test func wearDaysUseLocalDateAndSkinDiaryPersistsPrivately() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let products = GRDBProductRepository(database: database)
        let items = GRDBProductItemRepository(database: database)
        let daily = GRDBDailyRepository(database: database)
        let date = try PureDate(isoString: "2026-11-27")
        let format = ISO8601DateFormatter()
        let first = try #require(format.date(from: "2026-11-26T23:00:00Z"))
        let sameDay = try #require(format.date(from: "2026-11-27T02:00:00Z"))
        let nextDay = try #require(format.date(from: "2026-11-27T18:00:00Z"))
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let lens = try products.createProduct(.init(id: "usage-lens", categoryId: "cat-seed-l2_ln_cosmetic",
                                                    lensProfile: ProductLensProfile(replacementCycle: .monthly)))
        let item = try ProductItem(id: "lens-box", productId: lens.product.id, lifecycleStatus: .inUse,
                                   openedDate: date, lensEyeSide: .left, lensPower: "-2.50")
        _ = try items.createItem(.init(item: item), today: date)
        try daily.logUsage(itemID: item.id, on: nextDay, count: 2)
        try daily.logUsage(itemID: item.id, on: first, count: 1, notes: "私人使用备注")
        try daily.logUsage(itemID: item.id, on: sameDay, count: 2)
        let history = try daily.usageHistory(timeZone: zone)
        #expect(history.entries.map(\.usedOn.isoString) == ["2026-11-28", "2026-11-27", "2026-11-27"])
        #expect(history.lensTotals[item.id]?.wearCount == 5)
        #expect(history.lensTotals[item.id]?.daysSinceOpening == 2)
        #expect(try items.fetchItem(id: item.id)?.lastUsedAt == "2026-11-27T18:00:00Z")
        _ = try GRDBTrashRepository(database: database).softDeleteProductItem(id: item.id)
        #expect(throws: DailyRecordError.unavailableItem) { try daily.logUsage(itemID: item.id, on: first) }

        let media = ProductMediaStore(database: database, directory: dir.appendingPathComponent("Media"))
        try await media.installSkinDiary(.init(date: date, tags: [" 状态稳定 ", "状态稳定"], notes: "私人日记"),
                                         photos: [(Data([1]), Data([2])), (Data([3]), Data([4]))])
        let reopened = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let diary = try #require(try GRDBDailyRepository(database: reopened).skinDiary().first)
        #expect(diary.tags == ["状态稳定"])
        #expect(diary.notes == "私人日记")
        #expect(diary.assetIDs.count == 2)
        let photo = try #require(try await media.assetURL(id: diary.assetIDs[1]))
        #expect(try Data(contentsOf: photo) == Data([3]))
    }
}
