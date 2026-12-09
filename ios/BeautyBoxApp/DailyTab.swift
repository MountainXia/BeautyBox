import SwiftUI
import PhotosUI
import BeautyBoxCore
import BeautyBoxPersistence

struct DailyTab: View {
    let inventory: InventoryModel

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    RoutineView(inventory: inventory)
                } label: { Label("护肤流程", systemImage: "list.bullet.clipboard") }
                .accessibilityIdentifier("openRoutine")
                NavigationLink {
                    DailyUsageView(inventory: inventory)
                } label: { Label("单品使用打卡", systemImage: "checkmark.circle") }
                .accessibilityIdentifier("openUsageLog")
                NavigationLink {
                    SkinDiaryView(services: inventory.services)
                } label: { Label("肌肤日记", systemImage: "book.closed") }
                .accessibilityIdentifier("openSkinDiary")
            }
            .navigationTitle("日常")
        }
    }
}

private struct DailyUsageView: View {
    let inventory: InventoryModel
    @State private var history: UsageHistory?
    @State private var date = Date()
    @State private var adding = false
    @State private var failure: String?

    var body: some View {
        let selectedDay = try? LocalCalendarDate.pureDate(from: date)
        let entries = history?.entries.filter { $0.usedOn == selectedDay } ?? []
        List {
            DatePicker("查看日期", selection: $date, displayedComponents: .date)
                .environment(\.calendar, LocalCalendarDate.calendar)
            if let failure { Text(failure).foregroundStyle(.red) }
            if history == nil, failure == nil { ProgressView("正在加载") }
            if history != nil, entries.isEmpty {
                ContentUnavailableView("这天还没有使用打卡", systemImage: "calendar")
            }
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.itemLabel).font(.headline)
                        .accessibilityIdentifier("usageProduct")
                    let context = [entry.scene, entry.feeling, entry.notes].compactMap { $0 }.joined(separator: " · ")
                    if !context.isEmpty { Text(context).foregroundStyle(.secondary) }
                    if let totals = history?.lensTotals[entry.itemID] {
                        Text("本次 \(entry.wearCount) 次 · 累计佩戴 \(totals.wearCount) 次").font(.subheadline)
                        if let days = totals.daysSinceOpening {
                            Text("开封后有佩戴记录 \(days) 天").font(.subheadline)
                        } else {
                            Text("补录开封日期后可查看开封后的佩戴天数").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("单品使用打卡")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("记录使用", systemImage: "plus") }
                    .accessibilityIdentifier("newUsageLog")
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $adding) {
            DailyUsageEditor(inventory: inventory, initialDate: date) { savedDate in
                date = savedDate
                await reload()
            }
        }
    }

    private func reload() async {
        let database = inventory.services.database
        do {
            history = try await Task.detached { try GRDBDailyRepository(database: database).usageHistory() }.value
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

private struct DailyUsageEditor: View {
    let inventory: InventoryModel
    let didSave: (Date) async -> Void
    let options: [DailyItemOption]
    @State private var date: Date
    @State private var itemID: String?
    @State private var count = "1"
    @State private var scene = ""
    @State private var feeling = ""
    @State private var notes = ""
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(inventory: InventoryModel, initialDate: Date, didSave: @escaping (Date) async -> Void) {
        self.inventory = inventory
        options = DailyItemOption.options(from: inventory.entries)
        self.didSave = didSave
        _date = State(initialValue: initialDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("使用日期", selection: $date, displayedComponents: .date)
                    .environment(\.calendar, LocalCalendarDate.calendar)
                NavigationLink {
                    DailyUsageItemPicker(options: options, selection: $itemID)
                } label: {
                    LabeledContent("选择实物", value: options.first(where: { $0.id == itemID })?.label ?? "请选择")
                }
                .accessibilityIdentifier("chooseUsageItem")
                if options.first(where: { $0.id == itemID })?.isLens == true {
                    TextField("本次佩戴次数", text: $count).keyboardType(.numberPad)
                }
                TextField("场景（选填）", text: $scene)
                TextField("感受（选填）", text: $feeling)
                TextField("私人备注", text: $notes, axis: .vertical)
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("记录使用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving || itemID == nil).accessibilityIdentifier("saveUsageLog")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        guard let chosen = options.first(where: { $0.id == itemID }) else { return }
        guard let times = chosen.isLens ? Int(count.trimmingCharacters(in: .whitespacesAndNewlines)) : 1, times > 0 else {
            failure = DailyRecordError.invalidWearCount.localizedDescription
            return
        }
        saving = true
        let (database, when, scene, feeling, notes) = (inventory.services.database, date, self.scene, self.feeling, self.notes)
        Task {
            defer { saving = false }
            do {
                try await Task.detached {
                    try GRDBDailyRepository(database: database).logUsage(itemID: chosen.id, on: when, count: times,
                                                                        scene: scene, feeling: feeling, notes: notes)
                }.value
                await didSave(when)
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct DailyUsageItemPicker: View {
    let options: [DailyItemOption]
    @Binding var selection: String?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = options.filter { term.isEmpty || $0.label.localizedStandardContains(term) }
        List(matches) { option in
            Button {
                selection = option.id
                dismiss()
            } label: {
                HStack {
                    Text(option.label)
                    Spacer()
                    if selection == option.id { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
            }
            .accessibilityIdentifier("usageItemOption")
            .accessibilityLabel(option.label)
        }
        .overlay {
            if matches.isEmpty { ContentUnavailableView("没有可选的实物", systemImage: "shippingbox") }
        }
        .searchable(text: $search, prompt: "搜索产品")
        .navigationTitle("选择使用的实物")
    }
}

struct DailyItemOption: Identifiable, Sendable {
    let id: String
    let label: String
    let isLens: Bool

    static func options(from entries: [InventoryEntry]) -> [Self] {
        entries.flatMap { entry -> [Self] in
            let unit = entry.aggregate.category.defaultUnit
            let isLens = entry.aggregate.product.category.isLensCategory
            return entry.items.enumerated().compactMap { index, owned -> Self? in
                guard owned.record.archivedAt == nil, owned.item.lifecycleStatus.countsAsActiveOwned else { return nil }
                let label = [entry.name, "第 \(index + 1) \(unit)", owned.item.lensEyeSide?.displayName, owned.item.lensPower]
                    .compactMap { $0 }.joined(separator: " · ")
                return Self(id: owned.id, label: label, isLens: isLens)
            }
        }
    }
}

private struct SkinDiaryView: View {
    let services: AppStorageServices
    @State private var entries: [SkinDiaryEntry] = []
    @State private var adding = false
    @State private var failure: String?

    var body: some View {
        List {
            if let failure { Text(failure).foregroundStyle(.red) }
            if entries.isEmpty, failure == nil {
                ContentUnavailableView("还没有肌肤日记", systemImage: "book.closed")
            }
            ForEach(entries) { entry in
                Section(entry.date) {
                    if !entry.tags.isEmpty { Text(entry.tags.joined(separator: " · ")).foregroundStyle(.secondary) }
                    if let notes = entry.notes { Text(notes).accessibilityIdentifier("skinDiaryNote") }
                    ForEach(entry.assetIDs, id: \.self) {
                        StoredPhotoPreview(media: services.media, id: $0, title: "肌肤日记照片")
                    }
                    if entry.tags.isEmpty, entry.notes == nil, entry.assetIDs.isEmpty {
                        Text("仅记录日期").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("肌肤日记")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("写日记", systemImage: "plus") }
                    .accessibilityIdentifier("newSkinDiary")
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $adding) { SkinDiaryEditor(media: services.media) { await reload() } }
    }

    private func reload() async {
        let database = services.database
        do {
            entries = try await Task.detached { try GRDBDailyRepository(database: database).skinDiary() }.value
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

private struct SkinDiaryEditor: View {
    let media: ProductMediaStore
    let didSave: () async -> Void
    @State private var date = Date()
    @State private var tags: Set<String> = []
    @State private var notes = ""
    @State private var photos: [PhotosPickerItem] = []
    @State private var capturedPhotos: [Data] = []
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private let presets = ["状态稳定", "干燥紧绷", "T区微油", "轻微泛红", "起皮卡粉", "熬夜暗沉"]

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("日记日期", selection: $date, displayedComponents: .date)
                    .environment(\.calendar, LocalCalendarDate.calendar)
                Section("主观肤况") {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(presets, id: \.self) { tag in
                                Button {
                                    if tags.contains(tag) { tags.remove(tag) }
                                    else { tags.insert(tag) }
                                } label: {
                                    Text(tag).padding(8)
                                        .background(tags.contains(tag) ? DesignTokens.rose.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityAddTraits(tags.contains(tag) ? .isSelected : [])
                            }
                        }
                    }
                    TextField("私人备注", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("skinDiaryNotes")
                }
                let photoCount = photos.count + capturedPhotos.count
                if capturedPhotos.count < 9 {
                    PhotosPicker(selection: $photos, maxSelectionCount: 9 - capturedPhotos.count, matching: .images) {
                        Label("从相册选照片", systemImage: "photo.on.rectangle")
                    }
                }
                if photoCount < 9 {
                    CameraPhotoButton(title: "拍摄肌肤日记照片") { capturedPhotos.append($0) }
                }
                if photoCount > 0 {
                    Text("已选 \(photoCount) 张照片").foregroundStyle(.secondary)
                    Button("清除选中的照片") { photos = []; capturedPhotos = [] }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("写肌肤日记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving).accessibilityIdentifier("saveSkinDiary")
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
                var preparedPhotos: [PreparedPhoto] = []
                for bytes in capturedPhotos {
                    preparedPhotos.append(try await media.preparePhoto(bytes))
                }
                for photo in photos {
                    guard let bytes = try await photo.loadTransferable(type: Data.self) else { throw ProductMediaError.invalidImage }
                    preparedPhotos.append(try await media.preparePhoto(bytes))
                }
                let input = try SkinDiaryInput(date: LocalCalendarDate.pureDate(from: date),
                                               tags: presets.filter { tags.contains($0) }, notes: notes)
                try await media.addSkinDiary(input, preparedPhotos: preparedPhotos)
                await didSave()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
