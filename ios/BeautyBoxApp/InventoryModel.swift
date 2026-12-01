import SwiftUI
import BeautyBoxCore
import BeautyBoxPersistence

struct OwnedItem: Identifiable, Sendable {
    let record: ProductItemRecord
    let item: ProductItem
    let expiry: ExpiryEvaluationResult
    var id: String { item.id }
}

struct InventoryEntry: Identifiable, Sendable {
    let aggregate: ProductAggregate
    let items: [OwnedItem]
    var id: String { aggregate.product.id }
    var name: String { aggregate.product.name }
}

private struct InventorySnapshot: Sendable {
    var entries: [InventoryEntry]
    var categories: [CategoryRecord]
    var brands: [BrandRecord]
    var spending: MoneySummary
}

@MainActor @Observable
final class InventoryModel {
    let services: AppStorageServices
    private(set) var entries: [InventoryEntry] = []
    private(set) var categories: [CategoryRecord] = []
    private(set) var brands: [BrandRecord] = []
    private(set) var spending: MoneySummary?
    var message: String?
    private var generation = 0

    init(services: AppStorageServices) { self.services = services }

    nonisolated static func today() throws -> PureDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = Date()
        return try PureDate(year: calendar.component(.year, from: date),
                            month: calendar.component(.month, from: date),
                            day: calendar.component(.day, from: date))
    }

    func reload() async throws {
        generation += 1
        let ticket = generation
        let db = services.database
        let snapshot = try await Task.detached {
            let products = GRDBProductRepository(database: db)
            let items = GRDBProductItemRepository(database: db)
            let today = try InventoryModel.today()
            let entries = try products.listActiveProducts().map { aggregate in
                let owned = try items.listItems(productId: aggregate.product.id).map { record in
                    let item = try record.toDomainItem()
                    return OwnedItem(record: record, item: item,
                                     expiry: try items.evaluateExpiry(for: item, aggregate: aggregate, today: today))
                }
                return InventoryEntry(aggregate: aggregate, items: owned)
            }
            let currency = try DisplayCurrencyRepository(database: db).load()
            return try InventorySnapshot(entries: entries,
                                         categories: GRDBCategoryRepository(database: db).fetchDirectSelectable(),
                                         brands: GRDBBrandRepository(database: db).fetchAll(),
                                         spending: items.fetchSpendSummary(primaryCurrency: currency))
        }.value
        guard ticket == generation else { return }
        entries = snapshot.entries
        categories = snapshot.categories
        brands = snapshot.brands
        spending = snapshot.spending
    }

    func selectCurrency(_ currency: CurrencyCode) async {
        do {
            try DisplayCurrencyRepository(database: services.database).save(currency)
            try await reload()
        } catch { message = error.localizedDescription }
    }

    func transition(itemID: String, request: LifecycleTransitionRequest) async throws {
        let db = services.database
        _ = try await Task.detached {
            try GRDBProductItemRepository(database: db).transitionLifecycle(itemId: itemID, request: request)
        }.value
        do { try await reload() }
        catch { message = "状态已保存，刷新时出错。请重新打开妆匣。" }
    }

    func confirmExpiry(itemID: String, choice: ExpiryConfirmationChoice) async throws {
        let db = services.database
        _ = try await Task.detached {
            try GRDBProductItemRepository(database: db).confirmExpiry(
                itemId: itemID, choice: choice, today: InventoryModel.today()
            )
        }.value
        do { try await reload() }
        catch { message = "到期日已保存，刷新时出错。请重新打开妆匣。" }
    }

    func save(_ draft: ProductDraft) async throws {
        let db = services.database
        try await Task.detached { try draft.persist(in: db) }.value
        do { try await reload() }
        catch { message = "产品已保存，刷新时出错。请重新打开妆匣。" }
    }
}
