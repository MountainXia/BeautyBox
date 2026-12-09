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

extension CategoryRecord {
    func matchesCategoryQuery(_ query: String) -> Bool {
        name.localizedStandardContains(query) || code.localizedStandardContains(query)
    }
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
    private(set) var coverRevisions: [String: UUID] = [:]
    private(set) var trashRevision = UUID()
    var message: String?
    private var generation = 0

    init(services: AppStorageServices) { self.services = services }

    func coverDidChange(for productID: String) {
        coverRevisions[productID] = UUID()
    }

    var selectableCategories: [CategoryRecord] {
        categories.filter(\.allowDirectProduct).sorted { $0.sortOrder < $1.sortOrder }
    }

    func categoryPath(to id: String) -> [CategoryRecord] {
        var path: [CategoryRecord] = []
        var nextID: String? = id
        while let nextIDValue = nextID,
              let category = categories.first(where: { $0.id == nextIDValue }),
              category.level < (path.last?.level ?? 4) {
            path.append(category)
            nextID = category.parentId
        }
        return path.reversed()
    }

    func entries(inCategory id: String?) -> [InventoryEntry] {
        guard let id else { return entries }
        var matched = Set([id])
        // 分类仓储按层级返回，先纳入父节点再纳入它的子节点。
        for category in categories {
            if let parent = category.parentId, matched.contains(parent) {
                matched.insert(category.id)
            }
        }
        return entries.filter { matched.contains($0.aggregate.category.id) }
    }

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
            let itemsByProduct = try items.listInventoryItems()
            let entries = try products.listActiveProducts().map { aggregate in
                let owned = try itemsByProduct[aggregate.product.id, default: []].map { record in
                    let item = try record.toDomainItem()
                    return OwnedItem(record: record, item: item,
                                     expiry: try items.evaluateExpiry(for: item, aggregate: aggregate, today: today))
                }
                return InventoryEntry(aggregate: aggregate, items: owned)
            }
            let currency = try DisplayCurrencyRepository(database: db).load()
            return try InventorySnapshot(entries: entries,
                                         categories: GRDBCategoryRepository(database: db).fetchAllActive(),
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

    func addItem(to productID: String) async throws {
        let db = services.database
        let currency = spending?.primaryCurrency ?? .cny
        _ = try await Task.detached {
            let item = try ProductItem(id: UUID().uuidString.lowercased(), productId: productID)
            return try GRDBProductItemRepository(database: db).createItem(
                CreateProductItemInput(item: item, defaultCurrency: currency), today: InventoryModel.today()
            )
        }.value
        do { try await reload() }
        catch { message = "已新增一件，刷新时出错。请重新打开妆匣。" }
    }

    func removeBlankItem(from productID: String) async throws -> Bool {
        let db = services.database
        let id = try await Task.detached {
            try GRDBTrashRepository(database: db).softDeleteNewestBlankProductItem(productId: productID)
        }.value
        guard id != nil else { return false }
        trashDidChange()
        do { try await reload() }
        catch { message = "空白记录已移入回收站，刷新时出错。请重新打开妆匣。" }
        return true
    }

    func moveItemToTrash(itemID: String) async throws {
        let db = services.database
        _ = try await Task.detached {
            try GRDBTrashRepository(database: db).softDeleteProductItem(id: itemID)
        }.value
        trashDidChange()
        do { try await reload() }
        catch { message = "实物已移入回收站，刷新时出错。请重新打开妆匣。" }
    }

    func moveProductToTrash(productID: String) async throws {
        let db = services.database
        _ = try await Task.detached { try GRDBTrashRepository(database: db).softDeleteProduct(id: productID) }.value
        trashDidChange()
        do { try await reload() }
        catch { message = "产品已移入回收站，刷新时出错。请重新打开妆匣。" }
    }

    func trashDidChange() { trashRevision = UUID() }

    func maintainTrash() async {
        let database = services.database
        do {
            let purged = try await Task.detached { try GRDBTrashRepository(database: database).purgeExpiredTrash() }.value
            if purged.purgedItemCount + purged.purgedProductCount + purged.purgedLookCount > 0 {
                trashDidChange()
            }
            try await services.media.reconcile()
        } catch { message = "回收站或照片清理未完成，将在下次打开时重试。" }
    }
    func updateLensBox(itemID: String, eyeSide: LensEyeSide, power: String, batchCode: String) async throws {
        let db = services.database
        try await Task.detached {
            try GRDBProductItemRepository(database: db).updateLensBox(
                itemId: itemID, eyeSide: eyeSide, power: power, batchCode: batchCode
            )
        }.value
        do { try await reload() }
        catch { message = "美瞳单盒信息已保存，刷新时出错。请重新打开妆匣。" }
    }
}
