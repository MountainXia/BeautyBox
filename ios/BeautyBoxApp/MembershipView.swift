import SwiftUI
import StoreKit

struct MembershipView: View {
    @Environment(EntitlementService.self) private var entitlement
    @State private var showSubscriptions = false

    var body: some View {
        List {
            Section("当前权益") {
                Text(entitlement.hasPro ? "PRO" : "免费版")
                    .accessibilityIdentifier("membershipStatus")
                Text("查看已有数据、备份、恢复和导出始终可用。")
                    .foregroundStyle(.secondary)
            }
            Section("PRO") {
                if entitlement.isConfigured {
                    ForEach(entitlement.products) { product in
                        Button {
                            Task { await entitlement.purchase(product) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(product.displayName)
                                Text(product.displayPrice).font(.subheadline)
                            }
                        }
                        .disabled(entitlement.busy)
                        .accessibilityIdentifier("purchase-" + product.id)
                    }
                    if entitlement.products.isEmpty {
                        Button("重新读取商品") { Task { await entitlement.loadProducts() } }
                            .disabled(entitlement.busy)
                    }
                    Button("恢复购买") { Task { await entitlement.restorePurchases() } }
                        .disabled(entitlement.busy)
                    Button("管理订阅") { showSubscriptions = true }
                    if entitlement.busy { ProgressView() }
                    if let status = entitlement.status {
                        Text(status).foregroundStyle(.secondary).accessibilityIdentifier("membershipActionStatus")
                    }
                } else {
                    Text("当前版本尚未配置会员商品。")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("membershipUnconfigured")
                }
            }
        }
        .navigationTitle("会员")
        .manageSubscriptionsSheet(isPresented: $showSubscriptions)
        .task { await entitlement.loadProducts() }
    }
}
