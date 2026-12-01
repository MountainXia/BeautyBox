import Foundation
import BeautyBoxCore
import Testing
@testable import BeautyBoxPersistence

@Suite("日常记录与历史快照")
struct DailyRepositoryTests {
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
