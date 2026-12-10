import SwiftUI
import PhotosUI
import ImageIO
import BeautyBoxCore
import BeautyBoxPersistence

enum DesignTokens {
    static let rose = Color(red: 0.616, green: 0.408, blue: 0.396)
    static let cardRadius: CGFloat = 16
}

struct BeautyBoxTabs: View {
    @Bindable var model: InventoryModel
    @State private var add = false
    @State private var search = ""
    @State private var showCategories = false
    @State private var categoryID: String?
    @State private var lensCycle: ReplacementCycle?
    @State private var showCurrencies = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            NavigationStack {
                List {
                    Section("我的妆匣") {
                        LabeledContent("当前持有", value: "\(model.entries.reduce(0) { $0 + $1.aggregate.activeItemCount }) 件")
                        if let spending = model.spending {
                            Button { showCurrencies = true } label: {
                                LabeledContent("累计购买 · \(spending.primaryCurrency.rawValue)", value: spending.primaryTotal.displayString)
                            }
                        }
                        Button { add = true } label: { Label("新增产品", systemImage: "plus.circle") }
                    }
                    Section("临期与过期") {
                        let alerts = model.entries.filter { entry in
                            entry.items.contains { !$0.expiry.isActiveAlertSuppressed && [.expiringSoon, .expired].contains($0.expiry.status) }
                        }
                        if alerts.isEmpty { Text("当前没有临期或过期提醒").foregroundStyle(.secondary) }
                        rows(alerts)
                    }
                    Section("分类分布") {
                        let groups = Dictionary(grouping: model.entries, by: { $0.aggregate.category.name })
                        ForEach(groups.keys.sorted(), id: \.self) { category in
                            LabeledContent(category, value: "\(groups[category, default: []].reduce(0) { $0 + $1.aggregate.activeItemCount }) 件")
                        }
                    }
                }
                .navigationTitle("首页")
                .navigationDestination(for: String.self) { ProductDetail(model: model, id: $0) }
            }.tabItem { Label("首页", systemImage: "house") }
            NavigationStack {
                inventoryList
                .searchable(text: $search, prompt: "搜索产品、品牌或品类")
                .navigationTitle("妆匣")
                .toolbar { Button { add = true } label: { Label("新增产品", systemImage: "plus") }.accessibilityIdentifier("newProduct") }
                .navigationDestination(for: String.self) { ProductDetail(model: model, id: $0) }
            }.tabItem { Label("妆匣", systemImage: "shippingbox") }
            LookDiaryTab(inventory: model)
                .tabItem { Label("妆容", systemImage: "paintbrush") }
            DailyTab(inventory: model).tabItem { Label("日常", systemImage: "calendar") }
            NavigationStack {
                Form {
                    Picker("首页主币种", selection: Binding(get: { model.spending?.primaryCurrency ?? .cny },
                                                         set: { value in Task { await model.selectCurrency(value) } })) {
                        ForEach(CurrencyCode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    LabeledContent("数据存储", value: "本机私有空间")
                    NavigationLink {
                        TrashCenter(inventory: model)
                    } label: {
                        Label("7 天回收站", systemImage: "trash")
                    }
                    .accessibilityIdentifier("openTrashCenter")
                    NavigationLink {
                        DataToolsView(services: model.services)
                    } label: {
                        Label("备份、恢复与导出", systemImage: "externaldrive")
                    }
                    .accessibilityIdentifier("openDataTools")
                    NavigationLink {
                        MembershipView()
                    } label: {
                        Label("会员", systemImage: "star")
                    }
                    .accessibilityIdentifier("openMembership")
                }.navigationTitle("我的")
            }.tabItem { Label("我的", systemImage: "person") }
        }
        .tint(DesignTokens.rose)
        .sheet(isPresented: $add) { ProductEditor(model: model, draft: ProductDraft(currency: model.spending?.primaryCurrency ?? .cny)) }
        .sheet(isPresented: $showCategories) {
            InventoryCategoryPicker(model: model, selectedID: categoryID) { id in
                if categoryID != id { lensCycle = nil }
                categoryID = id
            }
        }
        .sheet(isPresented: $showCurrencies) {
            NavigationStack {
                List {
                    if let spending = model.spending {
                        LabeledContent(spending.primaryCurrency.rawValue, value: spending.primaryTotal.displayString)
                        ForEach(spending.otherCurrencyTotals, id: \.currency) {
                            LabeledContent($0.currency.rawValue, value: $0.totalAmount.displayString)
                        }
                    }
                }.navigationTitle("各币种购买金额")
                .toolbar { Button("完成") { showCurrencies = false } }
            }.presentationDetents([.medium, .large])
        }
        .alert("妆匣", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") { model.message = nil }
        } message: { Text(model.message ?? "") }
        .onChange(of: phase) { _, state in
            if state == .active {
                Task {
                    await model.maintainTrash()
                    do { try await model.reload() } catch { model.message = error.localizedDescription }
                }
            }
        }
    }

    private var inventoryList: some View {
        let path = categoryID.map { model.categoryPath(to: $0) } ?? []
        let scoped = model.entries(inCategory: categoryID)
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = scoped.filter { entry in
            (lensCycle == nil || lensCycle == entry.aggregate.product.lensProfile?.replacementCycle) &&
                (term.isEmpty || [entry.name, entry.aggregate.category.name, entry.aggregate.brand?.name ?? ""]
                    .contains { $0.localizedStandardContains(term) })
        }
        let cycles = Set(scoped.compactMap { $0.aggregate.product.lensProfile?.replacementCycle })
        return List {
            Section {
                Button { showCategories = true } label: {
                    Label(path.isEmpty ? "全部分类" : path.map(\.name).joined(separator: " › "), systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityIdentifier("inventoryCategoryFilter")
                if path.first?.code == "L1_LENS", !cycles.isEmpty || lensCycle != nil {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            cycleChip(nil)
                            ForEach(ReplacementCycle.allCases.filter { cycles.contains($0) || $0 == lensCycle }, id: \.self) {
                                cycleChip($0)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            if model.entries.isEmpty {
                ContentUnavailableView("妆匣里还没有产品", systemImage: "shippingbox", description: Text("轻点右上角加号，记录第一件产品。"))
            } else if matches.isEmpty {
                ContentUnavailableView {
                    Label("没有符合条件的产品", systemImage: "magnifyingglass")
                } actions: {
                    Button("清除筛选条件") {
                        search = ""
                        categoryID = nil
                        lensCycle = nil
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                rows(matches)
            }
        }
    }

    private func cycleChip(_ cycle: ReplacementCycle?) -> some View {
        let selected = lensCycle == cycle
        return Button {
            lensCycle = cycle
        } label: {
            Text(cycle?.displayName ?? "全部周期")
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(selected ? DesignTokens.rose.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("inventoryCycle-" + (cycle?.rawValue ?? "all"))
    }

    private func rows(_ entries: [InventoryEntry]) -> some View {
        ForEach(entries) { entry in
            InventoryProductRow(entry: entry, media: model.services.media, coverRevision: model.coverRevisions[entry.id])
        }
    }

}

private struct InventoryProductRow: View {
    let entry: InventoryEntry
    let media: ProductMediaStore
    let coverRevision: UUID?
    @State private var thumbnail: UIImage?

    var body: some View {
        NavigationLink(value: entry.id) {
            HStack(spacing: 12) {
                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Image(systemName: "shippingbox").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 46, height: 46)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(.headline)
                    Text("\(entry.aggregate.category.name) · \(entry.aggregate.activeItemCount) 件持有")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityValue(thumbnail == nil ? "" : "有封面")
        .task(id: coverRevision) {
            let url = try? await media.coverURL(productId: entry.id)
            guard !Task.isCancelled else { return }
            thumbnail = url.flatMap(Self.loadThumbnail)
        }
    }

    private static func loadThumbnail(from url: URL) -> UIImage? {
        // 旧媒体记录可能只有原图，限制解码大小，避免在列表中加载全尺寸照片。
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 160
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

private struct InventoryCategoryPicker: View {
    let model: InventoryModel
    let selectedID: String?
    let select: (String?) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            List {
                if term.isEmpty {
                    choice(nil)
                    ForEach(children(of: nil), id: \.id) { category in
                        categoryRow(category)
                    }
                } else {
                    let matches = model.categories.filter { $0.matchesCategoryQuery(term) }
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: term)
                    }
                    ForEach(matches, id: \.id) { category in
                        choice(category, title: model.categoryPath(to: category.id).map(\.name).joined(separator: " › "))
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索分类名称")
            .navigationTitle("筛选分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let category = model.categories.first(where: { $0.id == id }) {
                    List {
                        choice(category, title: "全部 · " + category.name)
                        ForEach(children(of: id), id: \.id) { child in
                            categoryRow(child)
                        }
                    }
                    .navigationTitle(category.name)
                }
            }
        }
    }

    private func children(of id: String?) -> [CategoryRecord] {
        model.categories.filter { $0.parentId == id }
    }

    @ViewBuilder
    private func categoryRow(_ category: CategoryRecord) -> some View {
        if children(of: category.id).isEmpty {
            choice(category)
        } else {
            NavigationLink(category.name, value: category.id)
                .accessibilityIdentifier("browseCategory-" + category.code)
        }
    }

    private func choice(_ category: CategoryRecord?, title: String? = nil) -> some View {
        Button {
            select(category?.id)
            dismiss()
        } label: {
            HStack {
                Text(title ?? category?.name ?? "全部分类")
                Spacer()
                if selectedID == category?.id {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selectedID == category?.id ? .isSelected : [])
        .accessibilityIdentifier("filterCategory-" + (category?.code ?? "all"))
    }
}

private struct EditorRoute: Identifiable {
    let id = UUID()
    var draft: ProductDraft
}

struct ProductDetail: View {
    let model: InventoryModel
    let id: String
    @State private var route: EditorRoute?
    @State private var lifecycleRoute: ItemLifecycleChange?
    @State private var expiryRoute: OwnedItem?
    @State private var lensBoxRoute: OwnedItem?
    @State private var showItemReduction = false
    @State private var expandedLifecycleItemID: String?
    @State private var showPhotoPicker = false
    @State private var picked: PhotosPickerItem?
    @State private var cover: UIImage?
    @State private var importing = false
    @State private var changingQuantity = false
    @State private var confirmProductRemoval = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let entry = model.entries.first(where: { $0.id == id }) {
                Section {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("产品封面")
                            .accessibilityAddTraits(.isImage)
                            .accessibilityIdentifier("productCover")
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(importing ? "正在导入" : (cover == nil ? "添加封面照片" : "更换封面照片"), systemImage: "photo")
                    }
                    .buttonStyle(.borderless)
                    .disabled(importing)
                    .accessibilityIdentifier("pickCover")
                    CameraPhotoButton(title: "拍摄封面照片") { bytes in
                        importCover { bytes }
                    }
                    .disabled(importing)
                    if let failure {
                        Text(failure).foregroundStyle(.red).accessibilityIdentifier("productCoverError")
                    }
                }
                Section("产品") {
                    Text(entry.name).font(.title3.bold())
                    LabeledContent("品类", value: entry.aggregate.category.name)
                    let held = "\(entry.aggregate.activeItemCount) \(entry.aggregate.category.defaultUnit)"
                    LabeledContent("当前持有", value: held)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("当前持有")
                        .accessibilityValue(held)
                        .accessibilityIdentifier("productHeldCount")
                    if let brand = entry.aggregate.brand { LabeledContent("品牌", value: brand.name) }
                    if let spec = entry.aggregate.product.spec {
                        LabeledContent("单件规格", value: spec.displayText)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("单件规格")
                            .accessibilityValue(spec.displayText)
                            .accessibilityIdentifier("productDetailSpec")
                    }
                    if let shade = entry.aggregate.product.shade {
                        LabeledContent("色号", value: shade)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("色号")
                            .accessibilityValue(shade)
                            .accessibilityIdentifier("productDetailShade")
                    }
                    if entry.items.isEmpty { Button("编辑主档") { edit(entry, nil) } }
                }
                let isLens = entry.aggregate.product.category.isLensCategory
                if isLens {
                    LensPairingSection(boxes: entry.items.map(\.item))
                }
                ForEach(Array(entry.items.enumerated()), id: \.element.id) { offset, owned in
                    Section("第 \(offset + 1) \(isLens ? "盒" : "件")") {
                        LabeledContent("状态", value: owned.item.lifecycleStatus.displayName)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("状态")
                            .accessibilityValue(owned.item.lifecycleStatus.displayName)
                            .accessibilityIdentifier("lifecycleStatus-\(offset + 1)")
                        let expanded = expandedLifecycleItemID == owned.id
                        Button {
                            expandedLifecycleItemID = expanded ? nil : owned.id
                        } label: {
                            Label("变更状态", systemImage: expanded ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("lifecycleMenu")
                        if expanded {
                            ForEach(LifecycleStatus.allCases.filter { owned.item.lifecycleStatus.allowsQuickChange(to: $0) }, id: \.self) { status in
                                Button(status.actionName(from: owned.item.lifecycleStatus)) {
                                    expandedLifecycleItemID = nil
                                    beginLifecycle(owned.item, status)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("lifecycle-\(status.rawValue)")
                            }
                        }
                        if let money = owned.item.purchasePrice {
                            LabeledContent("购买金额", value: money.displayString)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("购买金额")
                                .accessibilityValue(money.displayString)
                                .accessibilityIdentifier("itemPurchasePrice-\(offset + 1)")
                        }
                        if isLens {
                            lensBoxRows(for: owned, number: offset + 1)
                        }
                        expiryRows(for: owned)
                        Button("编辑产品与本件信息") { edit(entry, owned) }
                            .accessibilityIdentifier("editItem-\(offset + 1)")
                        if owned.item.lifecycleStatus != .unrecorded {
                            Menu("更多操作") {
                                Button("重置为未记录状态", role: .destructive) {
                                    beginLifecycle(owned.item, .unrecorded)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("移入整款产品", role: .destructive) { confirmProductRemoval = true }
                        .accessibilityIdentifier("removeWholeProduct")
                }
            } else { ContentUnavailableView("无法找到产品", systemImage: "shippingbox") }
        }
        .alert("将整款产品移入回收站？", isPresented: $confirmProductRemoval) {
            Button("取消", role: .cancel) {}
            Button("移入回收站", role: .destructive) {
                changeQuantity {
                    try await model.moveProductToTrash(productID: id)
                    dismiss()
                }
            }
        } message: {
            Text("这款产品和当前尚未删除的实物将保留 7 天，历史妆容快照仍会保留。")
        }
        .navigationTitle("产品详情")
        .toolbar {
            if let entry = model.entries.first(where: { $0.id == id }) {
                ToolbarItemGroup(placement: .primaryAction) {
                    if entry.aggregate.activeItemCount > 0 {
                        Button {
                            changeQuantity {
                                let blankRemoved = try await model.removeBlankItem(from: id)
                                showItemReduction = !blankRemoved
                            }
                        } label: {
                            Label("减少一件", systemImage: "minus")
                        }
                        .disabled(changingQuantity)
                        .accessibilityIdentifier("reduceOwnedItem")
                    }
                    Button {
                        changeQuantity { try await model.addItem(to: id) }
                    } label: {
                        Label("新增一件", systemImage: "plus")
                    }
                    .disabled(changingQuantity)
                    .accessibilityIdentifier("addOwnedItem")
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $picked, matching: .images)
        .sheet(item: $route) { ProductEditor(model: model, draft: $0.draft) }
        .sheet(item: $lifecycleRoute) { ItemLifecycleEditor(model: model, change: $0) }
        .sheet(item: $expiryRoute) { ItemExpiryConfirmationEditor(model: model, owned: $0) }
        .sheet(item: $lensBoxRoute) { LensBoxEditor(model: model, item: $0.item) }
        .sheet(isPresented: $showItemReduction) { ItemReductionSheet(model: model, productID: id) }
        .task(id: id) { await loadCover() }
        .onChange(of: picked) { _, photo in
            guard let photo else { return }
            importCover {
                guard let bytes = try await photo.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return bytes
            }
        }
    }

    private func changeQuantity(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !changingQuantity else { return }
        changingQuantity = true
        Task {
            defer { changingQuantity = false }
            do { try await operation() }
            catch { model.message = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func lensBoxRows(for owned: OwnedItem, number: Int) -> some View {
        let eye = (owned.item.lensEyeSide ?? .unspecified).displayName
        let profile = "\(eye) · \(owned.item.lensPower ?? "度数未记录")"
        LabeledContent("眼别与度数", value: profile)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("眼别与度数")
            .accessibilityValue(profile)
            .accessibilityIdentifier("lensBoxProfile-\(number)")
        if let batchCode = owned.item.batchCode {
            LabeledContent("批号", value: batchCode)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("批号")
                .accessibilityValue(batchCode)
                .accessibilityIdentifier("lensBoxBatch-\(number)")
        }
        Button("编辑本盒美瞳信息") { lensBoxRoute = owned }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("editLensBox-\(number)")
    }

    @ViewBuilder
    private func expiryRows(for owned: OwnedItem) -> some View {
        if let confirmed = owned.expiry.confirmedExpiryDate {
            LabeledContent("用户确认到期日", value: confirmed.isoString)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("用户确认到期日")
                .accessibilityValue(confirmed.isoString)
                .accessibilityIdentifier("confirmedExpiry")
        }
        if let computed = owned.expiry.computedExpiryDate {
            LabeledContent("系统推算到期日", value: computed.isoString)
        }
        LabeledContent("展示到期日", value: owned.expiry.effectiveExpiryDate?.isoString ?? "未记录")
        if owned.expiry.needsReconfirmationPrompt { Text("原始日期已变更，请复核已确认的到期日。") }
        Button(owned.expiry.confirmedExpiryDate == nil ? "确认到期日" : "修改确认到期日") {
            expiryRoute = owned
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("expiryConfirm")
    }

    private func edit(_ entry: InventoryEntry, _ item: OwnedItem?) {
        route = EditorRoute(draft: ProductDraft(entry: entry, item: item, currency: model.spending?.primaryCurrency ?? .cny))
    }

    private func importCover(load: @escaping () async throws -> Data) {
        importing = true
        failure = nil
        Task {
            defer { importing = false; picked = nil }
            do {
                let bytes = try await load()
                try await model.services.media.replaceCover(productId: id, imageData: bytes)
                model.coverDidChange(for: id)
                await loadCover()
            } catch { failure = error.localizedDescription }
        }
    }

    private func loadCover() async {
        do {
            let url = try await model.services.media.coverURL(productId: id)
            cover = url.flatMap { UIImage(contentsOfFile: $0.path) }
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    private func beginLifecycle(_ item: ProductItem, _ target: LifecycleStatus) {
        do {
            lifecycleRoute = try ItemLifecycleChange(item: item, target: target, today: InventoryModel.today())
        } catch { model.message = error.localizedDescription }
    }
}

private struct ItemReductionSheet: View {
    private struct Choice: Identifiable {
        let owned: OwnedItem
        let number: Int
        let title: String
        var id: String { owned.id }

        var detail: String {
            let item = owned.item
            return [
                item.lifecycleStatus.displayName,
                item.purchasePrice?.displayString,
                item.purchaseDate.map { "购买 \($0.isoString)" },
                item.manufactureDate.map { "生产 \($0.isoString)" },
                item.openedDate.map { "开封 \($0.isoString)" },
                item.packagingExpDate.map { "包装到期 \($0.isoString)" },
                item.lensEyeSide?.displayName,
                item.lensPower,
                item.batchCode
            ].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private enum Action {
        case finish, trash

        var title: String { self == .finish ? "标记为已用完" : "移入回收站" }
        var note: String {
            self == .finish
                ? "本件将退出当前持有，购买和使用历史会保留。"
                : "本件将移入 7 天回收站。彻底清理时也会清理本件的使用打卡，历史妆容快照仍会保留。"
        }
    }

    let model: InventoryModel
    let productID: String
    @State private var selectedID: String?
    @State private var action: Action = .trash
    @State private var confirming = false
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var choices: [Choice] {
        guard let product = model.entries.first(where: { $0.id == productID }) else { return [] }
        return product.items.enumerated().compactMap { offset, owned in
            guard owned.item.lifecycleStatus.countsAsActiveOwned else { return nil }
            return Choice(owned: owned, number: offset + 1, title: "第 \(offset + 1) \(product.aggregate.category.defaultUnit)")
        }
    }

    var body: some View {
        let choices = choices
        let selected = choices.first { $0.id == selectedID }
        NavigationStack {
            Form {
                if choices.isEmpty {
                    Text("当前没有可减少的实物。")
                } else {
                    Section("选择要减少的一件") {
                        ForEach(choices) { choice in
                            Button { selectedID = choice.id } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(choice.title)
                                        Text(choice.detail).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedID == choice.id { Image(systemName: "checkmark").accessibilityHidden(true) }
                                }
                            }
                            .accessibilityIdentifier("reduceChoice-\(choice.number)")
                            .accessibilityAddTraits(selectedID == choice.id ? .isSelected : [])
                        }
                    }
                    if let selected {
                        Section {
                            if selected.owned.item.lifecycleStatus == .inUse {
                                Button(Action.finish.title) { confirm(.finish) }
                            }
                            Button(Action.trash.title, role: .destructive) { confirm(.trash) }
                                .accessibilityIdentifier("requestMoveToTrash")
                        }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("减少持有数量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                        .accessibilityIdentifier("cancelItemReduction")
                }
            }
            .alert(action.title, isPresented: $confirming, presenting: selected) { choice in
                Button("取消", role: .cancel) {}
                Button("确认" + action.title, role: action == .trash ? .destructive : nil) {
                    let selectedAction = action
                    Task { await save(choice, action: selectedAction) }
                }
            } message: { choice in
                Text(choice.title + "。" + action.note)
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func confirm(_ action: Action) {
        self.action = action
        confirming = true
    }

    private func save(_ choice: Choice, action: Action) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            if action == .finish {
                let request = try LifecycleTransitionRequest(targetStatus: .finished, userConfirmed: true, today: InventoryModel.today())
                try await model.transition(itemID: choice.id, request: request)
            } else {
                try await model.moveItemToTrash(itemID: choice.id)
            }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

private struct LensPairingSection: View {
    let boxes: [ProductItem]

    var body: some View {
        let pairing = LensConstraintValidator.summarizePairing(boxes: boxes)
        if !pairing.leftBoxes.isEmpty || !pairing.rightBoxes.isEmpty {
            Section("左右眼配对") {
                HStack(alignment: .top, spacing: 16) {
                    eyeColumn(.left, boxes: pairing.leftBoxes)
                    eyeColumn(.right, boxes: pairing.rightBoxes)
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func eyeColumn(_ side: LensEyeSide, boxes: [ProductItem]) -> some View {
        let powers = boxes.map { $0.lensPower ?? "度数未记录" }
        let value = powers.isEmpty ? "无可用单盒" : powers.joined(separator: "、")
        return VStack(alignment: .leading, spacing: 4) {
            Text(side.displayName).font(.subheadline.weight(.semibold))
            Text(value).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side.displayName)
        .accessibilityValue(value)
        .accessibilityIdentifier("lensPair-\(side.rawValue)")
    }
}

private struct LensBoxEditor: View {
    let model: InventoryModel
    let item: ProductItem
    @State private var side: LensEyeSide
    @State private var power: String
    @State private var batchCode: String
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(model: InventoryModel, item: ProductItem) {
        self.model = model
        self.item = item
        _side = State(initialValue: item.lensEyeSide ?? .unspecified)
        _power = State(initialValue: item.lensPower ?? "")
        _batchCode = State(initialValue: item.batchCode ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("眼别", selection: $side) {
                    ForEach(LensEyeSide.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("lensBoxEyeSide")
                TextField("度数（选填，如 -2.50）", text: $power)
                    .keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("lensBoxPower")
                TextField("批号（选填）", text: $batchCode)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("lensBoxBatch")
                if let failure {
                    Text(failure).foregroundStyle(.red)
                        .accessibilityIdentifier("lensBoxError")
                }
            }
            .disabled(saving)
            .navigationTitle("编辑本盒美瞳信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(saving)
                        .accessibilityIdentifier("saveLensBox")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                try await model.updateLensBox(itemID: item.id, eyeSide: side, power: power, batchCode: batchCode)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct ItemExpiryConfirmationEditor: View {
    let model: InventoryModel
    let owned: OwnedItem
    @Environment(\.dismiss) private var dismiss
    @State private var dateText = ""
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if owned.expiry.needsReconfirmationPrompt {
                    Section {
                        Text("到期日相关信息已变更。请核对当前确认日期和新的推算日期。")
                    }
                }
                Section("用户确认到期日") {
                    TextField("YYYY-MM-DD", text: $dateText)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("expiryManualDate")
                }
                Section("系统推算") {
                    if let computed = owned.expiry.computedExpiryDate {
                        LabeledContent("系统推算到期日", value: computed.isoString)
                        Button("采纳推算到期日") { save(.adoptComputed(expectedDate: computed)) }
                            .accessibilityIdentifier("adoptExpiry")
                    } else {
                        Text("暂无推算到期日")
                    }
                }
                if let failure {
                    Text(failure).foregroundStyle(.red)
                }
            }
            .disabled(saving)
            .navigationTitle("确认到期日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                        .accessibilityIdentifier("cancelExpiryConfirmation")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            let date = try PureDate(isoString: dateText.trimmingCharacters(in: .whitespacesAndNewlines))
                            save(.manual(date))
                        } catch {
                            failure = "请输入有效日期，格式为 YYYY-MM-DD。"
                        }
                    }
                    .disabled(saving || dateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("saveExpiryConfirmation")
                }
            }
            .onAppear { dateText = owned.expiry.confirmedExpiryDate?.isoString ?? "" }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save(_ choice: ExpiryConfirmationChoice) {
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                try await model.confirmExpiry(itemID: owned.id, choice: choice)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private extension LifecycleStatus {
    var displayName: String {
        switch self {
        case .unrecorded: "未记录"
        case .unopened: "未开封"
        case .inUse: "使用中"
        case .finished: "已用完"
        }
    }

    func allowsQuickChange(to target: Self) -> Bool {
        target.isShortcutSelectable && target != self && (target != .finished || self == .inUse)
    }

    func actionName(from current: Self) -> String {
        switch self {
        case .unrecorded: "重置为未记录状态"
        case .unopened: current == .unrecorded ? "标记为未开封" : "退回未开封"
        case .inUse: current == .finished ? "恢复使用" : "记录开封"
        case .finished: "标记为已用完"
        }
    }
}

private struct ItemLifecycleChange: Identifiable {
    let item: ProductItem
    let target: LifecycleStatus
    let today: PureDate
    var id: String { item.id }

    var isOpening: Bool { target == .inUse && item.lifecycleStatus != .finished }
    var isResuming: Bool { target == .inUse && item.lifecycleStatus == .finished }

    var message: String {
        switch target {
        case .unrecorded: "将清除开封、用完、剩余量、生命周期备注和已确认到期日。照片、原始保质期与历史记录会保留。"
        case .unopened:
            item.lifecycleStatus == .unrecorded
                ? "如需补录生产日期、保质期或包装到期日，可在编辑页填写。"
                : "将清除开封和用完日期，剩余量恢复为 100%，并按未开封资料重新计算有效期。"
        case .finished: "将归入已用完记录，剩余量设为 0%，并停止主动临期提示。"
        case .inUse: isResuming ? "将清除用完日期并恢复有效期提醒。" : "请核对开封日期和开封后使用期限。"
        }
    }
}

private struct ItemLifecycleEditor: View {
    let model: InventoryModel
    let change: ItemLifecycleChange
    @Environment(\.dismiss) private var dismiss
    @State private var openedDate: String
    @State private var pao: String
    @State private var remaining: Int
    @State private var saving = false
    @State private var failure: String?

    init(model: InventoryModel, change: ItemLifecycleChange) {
        self.model = model
        self.change = change
        _openedDate = State(initialValue: change.today.isoString)
        _pao = State(initialValue: change.item.paoMonths.map(String.init) ?? "")
        _remaining = State(initialValue: change.isResuming ? 50 : change.item.remainingPercent ?? 100)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(change.message)
                if change.isOpening {
                    TextField("开封日期 YYYY-MM-DD", text: $openedDate)
                    TextField("开封后期限 PAO（月）", text: $pao).keyboardType(.numberPad)
                        .accessibilityIdentifier("lifecyclePAO")
                }
                if change.isOpening || change.isResuming {
                    Stepper("剩余量 \(remaining)%", value: $remaining, in: 1...100)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(change.target.actionName(from: change.item.lifecycleStatus))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                        .disabled(saving)
                        .accessibilityIdentifier("cancelLifecycle")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认", role: change.target == .unrecorded ? .destructive : nil) {
                        Task { await save() }
                    }
                    .disabled(saving)
                    .accessibilityIdentifier("confirmLifecycle")
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let dateText = openedDate.trimmingCharacters(in: .whitespacesAndNewlines)
            let monthsText = pao.trimmingCharacters(in: .whitespacesAndNewlines)
            let opened = change.isOpening && !dateText.isEmpty ? try PureDate(isoString: dateText) : nil
            let months = change.isOpening ? Int(monthsText) : nil
            if change.isOpening, !monthsText.isEmpty, (months ?? 0) <= 0 {
                failure = "开封后期限请输入正整数月数。"
                return
            }
            let reset = change.target == .unrecorded
            let request = LifecycleTransitionRequest(targetStatus: change.target,
                source: reset ? .dedicatedResetFlow : .quickAction, userConfirmed: true,
                openedDateInput: opened, paoMonthsInput: months,
                remainingPercentInput: change.isOpening || change.isResuming ? remaining : nil,
                today: change.today)
            try await model.transition(itemID: change.item.id, request: request)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
