import Foundation
import SwiftUI
import BeautyBoxCore
import BeautyBoxPersistence

struct ProductDraft: Sendable {
    let entry: InventoryEntry?
    let original: OwnedItem?
    let productID: String
    var categoryID: String
    var brand: String
    var shade: String
    var name: String
    var specValue: String
    var specUnit: SpecUnit?
    var customSpecUnit: String
    var price: String
    var currency: CurrencyCode
    var initialStatus: LifecycleStatus
    var manufactureDate: String
    var shelfMonths: String
    var packageDate: String
    var openedDate: String
    var paoMonths: String
    var cycle: ReplacementCycle?

    init(entry: InventoryEntry? = nil, item: OwnedItem? = nil, currency: CurrencyCode) {
        self.entry = entry
        original = item
        productID = entry?.id ?? UUID().uuidString.lowercased()
        categoryID = entry?.aggregate.category.id ?? ""
        let product = entry?.aggregate.product
        brand = product?.brandName ?? ""
        shade = product?.shade ?? ""
        name = product?.isCustomName == true ? product?.name ?? "" : ""
        specValue = product?.spec?.value?.description ?? ""
        specUnit = product?.spec?.unit
        customSpecUnit = product?.spec?.customUnit ?? ""
        price = item?.item.purchasePrice?.decimalString ?? ""
        self.currency = item.flatMap { try? CurrencyCode.parse($0.record.currencyCode) } ?? currency
        initialStatus = item?.item.lifecycleStatus ?? .unrecorded
        manufactureDate = item?.item.manufactureDate?.isoString ?? ""
        shelfMonths = item?.item.unopenedShelfMonths.map(String.init) ?? ""
        openedDate = item?.item.openedDate?.isoString ?? ""
        paoMonths = item?.item.paoMonths.map(String.init) ?? ""
        packageDate = item?.item.packagingExpDate?.isoString ?? ""
        cycle = product?.lensProfile?.replacementCycle
    }

    func persist(in database: BeautyBoxDatabase) throws {
        let repo = GRDBProductRepository(database: database)
        let today = try InventoryModel.today()
        let existing = entry?.aggregate
        let category = try GRDBCategoryRepository(database: database).fetchById(categoryID)
        let lens = try category?.toDomainMeta().isLensCategory == true
        var profile = existing?.product.lensProfile
        if lens, profile?.replacementCycle != cycle {
            profile = cycle.map { ProductLensProfile(replacementCycle: $0, baseCurveMm: profile?.baseCurveMm,
                                                     diameterMm: profile?.diameterMm, waterContentPercent: profile?.waterContentPercent,
                                                     packPieceCount: profile?.packPieceCount, colorPattern: profile?.colorPattern) }
        } else if !lens { profile = nil }

        if existing?.product.lensProfile != nil && profile == nil {
            throw ProductDraftError.wouldRemoveLensProfile
        }

        let trimmed = price.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = trimmed.isEmpty ? nil : try MoneyCalculator.parse(decimalString: trimmed, currency: currency)
        let spec = try productSpec()
        let dates = try expiryDates()
        let shelf = try positiveMonths(shelfMonths, label: "未开封保质期")
        let pao = try positiveMonths(paoMonths, label: "开封后使用期限")
        if let existing {
            let input = UpdateProductInput(brandName: brand, categoryId: categoryID, editedName: name,
                                           explicitRefreshNameToSuggested: existing.product.isCustomName && name.isEmpty,
                                           shade: shade, spec: spec, lensProfile: profile,
                                           notesPrivate: existing.notesPrivate, categoryAttrsSchemaVer: existing.categoryAttrsSchemaVer,
                                           categoryAttrsJson: existing.categoryAttrsJson)
            if let original {
                var item = original.item
                item.purchasePrice = amount
                item.manufactureDate = dates.manufactured
                item.unopenedShelfMonths = shelf
                item.packagingExpDate = dates.packaging
                item.openedDate = dates.opened
                item.paoMonths = pao
                _ = try repo.updateProduct(id: productID, input: input, item: item,
                                           acquireChannel: original.record.acquireChannel, today: today)
            } else {
                _ = try repo.updateProduct(id: productID, input: input)
            }
        } else {
            let product = CreateProductInput(id: productID, brandName: brand, categoryId: categoryID,
                                             editedName: name, shade: shade, spec: spec, lensProfile: profile)
            let item = try ProductItem(id: UUID().uuidString.lowercased(), productId: productID, purchasePrice: amount,
                                       lifecycleStatus: initialStatus, manufactureDate: dates.manufactured,
                                       unopenedShelfMonths: shelf, packagingExpDate: dates.packaging,
                                       openedDate: dates.opened, paoMonths: pao)
            _ = try repo.createProduct(product, firstItem: CreateProductItemInput(item: item, defaultCurrency: currency), today: today)
        }
    }

    private func productSpec() throws -> ProductSpec? {
        let saved = entry?.aggregate.product.spec
        if specValue == (saved?.value?.description ?? ""), specUnit == saved?.unit,
           customSpecUnit == (saved?.customUnit ?? "") {
            return saved
        }

        let raw = specValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let specUnit else {
            guard raw.isEmpty else { throw ProductDraftError.missingSpecUnit }
            return nil
        }
        guard !raw.isEmpty else {
            return ProductSpec(value: nil, unit: specUnit, customUnit: customSpecUnit)
        }

        let separator = Locale.current.decimalSeparator ?? "."
        let canonical = raw.replacingOccurrences(of: separator, with: ".")
        guard canonical.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX")), value > 0 else {
            throw ProductDraftError.invalidSpecValue
        }
        return ProductSpec(value: value, unit: specUnit, customUnit: customSpecUnit)
    }

    func expiryDates() throws -> (manufactured: PureDate?, packaging: PureDate?, opened: PureDate?) {
        func date(_ text: String) throws -> PureDate? {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : try PureDate(isoString: text)
        }
        let dates = try (date(manufactureDate), date(packageDate), date(openedDate))
        if let manufactured = dates.0, let opened = dates.2, opened < manufactured {
            throw DomainError.openedDateBeforeManufactureDate(opened: opened, manufacture: manufactured)
        }
        return dates
    }

    private func positiveMonths(_ raw: String, label: String) throws -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let months = Int(text), months > 0 else { throw ProductDraftError.invalidMonths(label) }
        return months
    }
}

struct ProductEditor: View {
    let model: InventoryModel
    @State var draft: ProductDraft
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("产品") {
                    NavigationLink {
                        CategorySelector(categories: model.selectableCategories, selection: $draft.categoryID)
                    } label: {
                        LabeledContent("品类", value: model.categories.first { $0.id == draft.categoryID }?.name ?? "请选择")
                    }.accessibilityIdentifier("chooseCategory")
                    TextField("品牌（选填）", text: $draft.brand)
                    if !model.brands.isEmpty {
                        Menu("选择已有品牌") {
                            ForEach(model.brands, id: \.id) { brand in Button(brand.name) { draft.brand = brand.name } }
                        }
                    }
                    TextField("色号（选填）", text: $draft.shade).accessibilityIdentifier("productShade")
                    TextField(suggestedName, text: $draft.name)
                        .accessibilityLabel("产品名称").accessibilityIdentifier("productName")
                    if let category = model.categories.first(where: { $0.id == draft.categoryID }),
                       (try? category.toDomainMeta().isLensCategory) == true {
                        Picker("更换周期", selection: $draft.cycle) {
                            Text("未记录").tag(nil as ReplacementCycle?)
                            ForEach(ReplacementCycle.allCases, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("productReplacementCycle")
                    }
                }
                if draft.original != nil || draft.entry == nil {
                    Section("单件信息") {
                        TextField("购买金额（选填）", text: $draft.price).keyboardType(.decimalPad)
                            .accessibilityIdentifier("itemPrice")
                        Picker("币种", selection: $draft.currency) {
                            ForEach(CurrencyCode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        if draft.entry == nil {
                            Picker("状态", selection: $draft.initialStatus) {
                                Text("未记录").tag(LifecycleStatus.unrecorded)
                                Text("未开封").tag(LifecycleStatus.unopened)
                            }
                        }
                    }
                    Section("有效期（选填）") {
                        TextField("生产日期 YYYY-MM-DD", text: $draft.manufactureDate)
                        TextField("未开封保质期（月）", text: $draft.shelfMonths).keyboardType(.numberPad)
                        TextField("包装到期日 YYYY-MM-DD", text: $draft.packageDate)
                        if draft.initialStatus == .inUse || draft.initialStatus == .finished {
                            TextField("开封日期 YYYY-MM-DD", text: $draft.openedDate)
                        }
                        TextField("开封后使用期限（月）", text: $draft.paoMonths).keyboardType(.numberPad)
                        if dateConflict {
                            Text("开封日期不能早于生产日期。").foregroundStyle(.red)
                        }
                    }
                }
                Section("单件规格（选填）") {
                    TextField("规格数值", text: $draft.specValue)
                        .keyboardType(.decimalPad).accessibilityIdentifier("productSpecValue")
                    Picker("规格单位", selection: $draft.specUnit) {
                        Text("不填").tag(nil as SpecUnit?)
                        ForEach(SpecUnit.allCases, id: \.self) { unit in
                            Text(unit.rawValue).tag(Optional(unit))
                                .accessibilityIdentifier("productSpecOption-" + unit.rawValue)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("productSpecUnit")
                    if draft.specUnit == .other {
                        TextField("自定义规格单位", text: $draft.customSpecUnit)
                            .accessibilityIdentifier("productSpecCustomUnit")
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(draft.entry == nil ? "新增产品" : "编辑产品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            do { try await model.save(draft); dismiss() }
                            catch { failure = error.localizedDescription; saving = false }
                        }
                    }.disabled(draft.categoryID.isEmpty || dateConflict || saving).accessibilityIdentifier("saveProduct")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var dateConflict: Bool {
        do {
            _ = try draft.expiryDates()
            return false
        } catch DomainError.openedDateBeforeManufactureDate {
            return true
        } catch {
            return false
        }
    }

    private var suggestedName: String {
        let category = model.categories.first { $0.id == draft.categoryID }
        return ProductNameComposer.composeSuggestedName(brandName: draft.brand, leafCategoryName: category?.name, shade: draft.shade)
    }
}

private struct CategorySelector: View {
    let categories: [CategoryRecord]
    @Binding var selection: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        List(categories.filter { term.isEmpty || $0.matchesCategoryQuery(term) }, id: \.id) { category in
            Button {
                selection = category.id
                dismiss()
            } label: {
                HStack {
                    Text(category.name)
                    Spacer()
                    if selection == category.id { Image(systemName: "checkmark") }
                }
            }.accessibilityIdentifier("category-" + category.code)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索品类")
        .navigationTitle("选择品类")
    }
}


private enum ProductDraftError: LocalizedError {
    case wouldRemoveLensProfile
    case invalidMonths(String)
    case invalidSpecValue
    case missingSpecUnit

    var errorDescription: String? {
        switch self {
        case .wouldRemoveLensProfile: "这次修改会清除已有美瞳档案。请保留美瞳品类和更换周期。"
        case .invalidSpecValue: "单件规格请输入大于零的数字。"
        case .missingSpecUnit: "请为填写的单件规格选择单位。"
        case let .invalidMonths(label): "\(label)请输入正整数月数。"
        }
    }
}
