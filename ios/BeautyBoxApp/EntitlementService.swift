import BeautyBoxCore
import Foundation
import Observation
import StoreKit

@MainActor
@Observable
final class EntitlementService {
    let catalog: StoreCatalog
    private(set) var hasPro = false
    private(set) var products: [StoreKit.Product] = []
    private(set) var busy = false
    private(set) var status: String?
    private var refreshVersion = 0

    var isConfigured: Bool { !catalog.productIDs.isEmpty }

    init(bundle: Bundle = .main) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["BEAUTYBOX_LOCAL_STOREKIT_TEST"] == "1" {
            catalog = StoreCatalog(productIDs: ["app.beautybox.native.localtest.monthly",
                                                "app.beautybox.native.localtest.lifetime"], freeLimits: [:])
            return
        }
        #endif
        if let url = bundle.url(forResource: "StoreCatalog", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let configured = try? JSONDecoder().decode(StoreCatalog.self, from: data) {
            catalog = configured
        } else {
            catalog = StoreCatalog(productIDs: [], freeLimits: [:])
        }
    }

    func freeLimit(for feature: String) -> Int? {
        catalog.limit(for: feature, hasPro: hasPro)
    }

    func observeTransactions() async {
        guard isConfigured else { return }
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result,
                  catalog.productIDs.contains(transaction.productID),
                  supports(transaction.productType) else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func refresh() async {
        guard isConfigured else { return }
        refreshVersion += 1
        let version = refreshVersion
        var entitled = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               supports(transaction.productType),
               catalog.grantsPro(productID: transaction.productID,
                                 isRevoked: transaction.revocationDate != nil,
                                 isUpgraded: transaction.isUpgraded) {
                entitled = true
            }
        }
        if version == refreshVersion, !Task.isCancelled { hasPro = entitled }
    }

    func loadProducts() async {
        guard isConfigured, !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            let available = try await StoreKit.Product.products(for: catalog.productIDs)
            let byID = Dictionary(uniqueKeysWithValues: available.filter { supports($0.type) }.map { ($0.id, $0) })
            products = catalog.productIDs.compactMap { byID[$0] }
            if products.isEmpty { status = "商店暂无可用商品，可稍后重试。" }
        } catch {
            status = "暂时无法读取商店商品，请稍后重试。"
        }
    }

    func purchase(_ product: StoreKit.Product) async {
        guard catalog.productIDs.contains(product.id), supports(product.type), !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refresh()
                await transaction.finish()
            case .success(.unverified):
                status = "购买暂未通过验证，请稍后尝试恢复购买。"
            case .pending:
                status = "购买待 Apple 确认。"
            case .userCancelled:
                status = "已取消购买。"
            @unknown default:
                status = "暂时无法确认购买结果。"
            }
        } catch StoreKitError.userCancelled {
            status = "已取消购买。"
        } catch let error as SKError where error.code == .paymentCancelled {
            status = "已取消购买。"
        } catch {
            status = "暂时无法完成购买，请稍后重试。"
        }
    }

    func restorePurchases() async {
        guard isConfigured, !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            status = hasPro ? "已恢复 PRO 权益。" : "未找到有效的 PRO 购买记录。"
        } catch {
            status = "暂时无法恢复购买，请稍后重试。"
        }
    }

    private func supports(_ type: StoreKit.Product.ProductType) -> Bool {
        type == .autoRenewable || type == .nonConsumable
    }
}
