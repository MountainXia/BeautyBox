import SwiftUI
import PhotosUI
import BeautyBoxCore
import BeautyBoxPersistence

@MainActor
struct LookDiaryTab: View {
    let inventory: InventoryModel
    @State private var model: LookDiaryModel
    @State private var editor: LookDiaryDraft?

    init(inventory: InventoryModel) {
        self.inventory = inventory
        _model = State(initialValue: LookDiaryModel(database: inventory.services.database))
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = model.message {
                    Section {
                        Text(message).foregroundStyle(.secondary)
                        Button("重新加载") { Task { await model.reload() } }
                    }
                }
                if model.looks.isEmpty, model.message == nil {
                    if model.loading {
                        ProgressView("正在加载妆容")
                    } else {
                        ContentUnavailableView("还没有妆容记录", systemImage: "paintbrush",
                                               description: Text("轻点右上角加号，记录一次妆容。"))
                    }
                }
                if !model.recentlyDeleted.isEmpty {
                    NavigationLink {
                        RecentlyDeletedLooks(model: model)
                    } label: {
                        LabeledContent("最近删除", value: "\(model.recentlyDeleted.count) 条")
                    }
                    .accessibilityIdentifier("recentlyDeletedLooks")
                }
                ForEach(model.looks, id: \.look.id) { entry in
                    NavigationLink(value: entry.look.id) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.look.name).font(.headline)
                            Text([entry.look.lookDate, entry.look.style, entry.look.scene].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("妆容")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = LookDiaryDraft() } label: { Label("新增妆容", systemImage: "plus") }
                        .accessibilityIdentifier("newLook")
                }
            }
            .navigationDestination(for: String.self) { id in
                if let entry = model.looks.first(where: { $0.look.id == id }) {
                    LookDiaryDetail(entry: entry, services: inventory.services, edit: { editor = LookDiaryDraft(entry: entry) },
                                    remove: { try await model.delete(id: id) })
                } else {
                    ContentUnavailableView("无法找到妆容记录", systemImage: "paintbrush")
                }
            }
            .refreshable { await model.reload() }
        }
        .task(id: inventory.trashRevision) { await model.reload() }
        .sheet(item: $editor) { draft in LookDiaryEditor(model: model, inventory: inventory, draft: draft) }
    }
}

@MainActor @Observable
private final class LookDiaryModel {
    let database: BeautyBoxDatabase
    private(set) var looks: [LookAggregate] = []
    private(set) var recentlyDeleted: [TrashEntry] = []
    private(set) var loading = true
    private(set) var message: String?
    private var generation = 0

    init(database: BeautyBoxDatabase) { self.database = database }

    func reload() async {
        generation += 1
        let ticket = generation
        let db = database
        do {
            let saved = try await Task.detached {
                (try GRDBLookRepository(database: db).listActiveLooks(),
                 try GRDBTrashRepository(database: db).listTopLevelTrashedEntries().filter { $0.kind == .look })
            }.value
            guard ticket == generation else { return }
            (looks, recentlyDeleted) = saved
            message = nil
        } catch {
            guard ticket == generation else { return }
            message = "无法加载妆容记录，请重试。"
        }
        loading = false
    }

    func save(_ draft: LookDiaryDraft) async throws {
        let db = database
        try await Task.detached { try draft.persist(in: db) }.value
        await reload()
    }

    func delete(id: String) async throws {
        let db = database
        _ = try await Task.detached { try GRDBTrashRepository(database: db).softDeleteLook(id: id) }.value
        await reload()
    }

    func restore(_ entry: TrashEntry) async {
        let db = database
        do {
            try await Task.detached { try GRDBTrashRepository(database: db).restoreBatch([entry]) }.value
            await reload()
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct RecentlyDeletedLooks: View {
    let model: LookDiaryModel
    @State private var restoring = false

    var body: some View {
        List {
            if let message = model.message { Text(message).foregroundStyle(.secondary) }
            if model.recentlyDeleted.isEmpty {
                ContentUnavailableView("没有最近删除的妆容", systemImage: "trash")
            }
            ForEach(model.recentlyDeleted, id: \.id) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.title)
                        Text("保留至 \(String(entry.trashExpiresAt.prefix(10)))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("恢复") {
                        restoring = true
                        Task {
                            defer { restoring = false }
                            await model.restore(entry)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("restoreLook")
                }
            }
        }
        .disabled(restoring)
        .navigationTitle("最近删除")
    }
}

private struct LookDiaryDetail: View {
    let entry: LookAggregate
    let services: AppStorageServices
    let edit: () -> Void
    let remove: () async throws -> Void
    @State private var confirmRemove = false
    @State private var removing = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let look = entry.look
        let ratings: [(String, Int?)] = [
            ("整体满意度", look.selfRating), ("妆容协调度", look.coordinationRating),
            ("色彩表现", look.colorRating), ("持妆表现", look.wearRating)
        ]
        List {
            Section {
                Text(look.name).font(.title3.bold()).accessibilityIdentifier("lookTitle")
                LabeledContent("妆容日期", value: look.lookDate)
                if let style = look.style { LabeledContent("妆容风格", value: style) }
                if let scene = look.scene { LabeledContent("适用场景", value: scene) }
                if !entry.tags.isEmpty { LabeledContent("标签", value: entry.tags.joined(separator: "、")) }
            }
            LookPhotoSection(lookID: look.id, media: services.media)
            NavigationLink {
                WearTimeline(lookID: look.id, services: services)
            } label: {
                Label("持妆时间线", systemImage: "clock")
            }
            .accessibilityIdentifier("openWearTimeline")
            if ratings.contains(where: { $0.1 != nil }) {
                Section("评分") {
                    ForEach(ratings, id: \.0) { title, value in
                        if let value {
                            LabeledContent(title, value: "\(value) 星")
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(title)
                                .accessibilityValue("\(value) 星")
                        }
                    }
                }
            }
            if let notes = look.notesPrivate, !notes.isEmpty {
                Section("私人备注") { Text(notes).accessibilityIdentifier("lookNotesDetail") }
            }
            if !entry.linkedItems.isEmpty {
                Section("关联产品") {
                    ForEach(entry.linkedItems, id: \.id) { link in
                        LookSnapshotLabel(link: link)
                    }
                }
            }
            Section {
                Button("移入回收站", role: .destructive) { confirmRemove = true }
                    .accessibilityIdentifier("deleteLook")
                if let failure { Text(failure).foregroundStyle(.red) }
            }
        }
        .disabled(removing)
        .navigationTitle("妆容详情")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                NavigationLink {
                    LookShareView(entry: entry, services: services)
                } label: {
                    Label("生成分享图片", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("openLookShare")
                Button("编辑", action: edit).accessibilityIdentifier("editLook")
            }
        }
        .alert("将妆容移入回收站？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("移入回收站", role: .destructive) {
                removing = true
                Task {
                    defer { removing = false }
                    do {
                        try await remove()
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
            }
        } message: {
            Text("可在 7 天内从「最近删除」恢复这条妆容。")
        }
    }
}

private struct LookPhotoSection: View {
    let lookID: String
    let media: ProductMediaStore
    @State private var photos: [LookPhoto] = []
    @State private var mainSelection: PhotosPickerItem?
    @State private var detailSelection: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var failure: String?
    @State private var opened: LookPhoto?

    var body: some View {
        Section("妆容照片") {
            if !photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(photos) { photo in
                            Button { opened = photo } label: {
                                VStack {
                                    localPhoto(photo.thumbnailURL)
                                        .frame(width: 82, height: 82)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    Text(photo.isMain ? "主照" : "细节照").font(.caption)
                                }
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier(photo.isMain ? "lookMainPhoto" : "lookDetailPhoto")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            PhotosPicker(selection: $mainSelection, matching: .images) {
                Label(photos.contains(where: \.isMain) ? "更换主照" : "添加主照", systemImage: "photo")
            }
            .disabled(importing)
            .accessibilityIdentifier("pickLookMainPhoto")
            PhotosPicker(selection: $detailSelection, maxSelectionCount: 9, matching: .images) {
                Label("添加细节照", systemImage: "photo.on.rectangle")
            }
            .disabled(importing)
            .accessibilityIdentifier("pickLookDetailPhotos")
            CameraPhotoButton(title: "拍摄主照") { bytes in
                importPhotos(main: true) { [try await media.preparePhoto(bytes)] }
            }
            .disabled(importing)
            CameraPhotoButton(title: "拍摄细节照") { bytes in
                importPhotos(main: false) { [try await media.preparePhoto(bytes)] }
            }
            .disabled(importing)
            if importing { ProgressView("正在导入照片") }
            if let failure { Text(failure).foregroundStyle(.red) }
        }
        .task(id: lookID) { await reload() }
        .onChange(of: mainSelection) { _, selection in
            if let selection { importPhotos(main: true) { try await load([selection]) } }
        }
        .onChange(of: detailSelection) { _, selections in
            if !selections.isEmpty { importPhotos(main: false) { try await load(selections) } }
        }
        .sheet(item: $opened) { photo in
            LocalPhotoViewer(url: photo.url, title: photo.isMain ? "主照" : "细节照") {
                Task {
                    do {
                        try await media.removeLookPhoto(lookID: lookID, assetID: photo.id)
                        opened = nil
                        await reload()
                    } catch {
                        opened = nil
                        failure = error.localizedDescription
                    }
                }
            }
        }
    }

    private func reload() async {
        do { photos = try await media.lookPhotos(lookID: lookID) }
        catch { failure = error.localizedDescription }
    }

    private func load(_ selections: [PhotosPickerItem]) async throws -> [PreparedPhoto] {
        var images: [PreparedPhoto] = []
        for selection in selections {
            guard let bytes = try await selection.loadTransferable(type: Data.self) else {
                throw ProductMediaError.invalidImage
            }
            images.append(try await media.preparePhoto(bytes))
        }
        return images
    }

    private func importPhotos(main: Bool, load: @escaping () async throws -> [PreparedPhoto]) {
        importing = true
        failure = nil
        Task {
            defer { importing = false; mainSelection = nil; detailSelection = [] }
            do {
                let images = try await load()
                try await media.addLookPhotos(lookID: lookID, preparedPhotos: images, main: main)
                await reload()
            } catch { failure = error.localizedDescription }
        }
    }
}

@ViewBuilder
func localPhoto(_ url: URL, scaledToFit: Bool = false) -> some View {
    if let image = UIImage(contentsOfFile: url.path) {
        Image(uiImage: image).resizable().aspectRatio(contentMode: scaledToFit ? .fit : .fill)
    } else {
        Image(systemName: "photo").foregroundStyle(.secondary)
    }
}

struct LocalPhotoViewer: View {
    let url: URL
    let title: String
    var remove: (() -> Void)? = nil
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    init(url: URL, title: String, remove: (() -> Void)? = nil) {
        self.url = url
        self.title = title
        self.remove = remove
    }

    var body: some View {
        NavigationStack {
            localPhoto(url, scaledToFit: true)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button("完成") { dismiss() }
                    if remove != nil {
                        Button("移除照片", role: .destructive) { confirming = true }
                    }
                }
                .alert("移除这张照片？", isPresented: $confirming) {
                    Button("取消", role: .cancel) {}
                    Button("移除", role: .destructive) { remove?() }
                }
        }
    }
}

private struct LookDiaryDraft: Identifiable, Sendable {
    let id: String
    let editing: Bool
    var name: String
    var date: Date
    var style: String
    var scene: String
    var tags: [String]
    var notes: String
    var selfRating: Int?
    var coordinationRating: Int?
    var colorRating: Int?
    var wearRating: Int?
    let existingLinks: [LookProductItemRecord]
    var addedItemIDs: [String] = []
    var removedSnapshotIDs: Set<String> = []

    var retainedLinks: [LookProductItemRecord] {
        existingLinks.filter { !removedSnapshotIDs.contains($0.id) }
    }

    init(entry: LookAggregate? = nil) {
        let look = entry?.look
        id = look?.id ?? UUID().uuidString.lowercased()
        editing = look != nil
        name = look?.name ?? ""
        date = look.flatMap { LocalCalendarDate.date(from: $0.lookDate) } ?? Date()
        style = look?.style ?? ""
        scene = look?.scene ?? ""
        tags = entry?.tags ?? []
        notes = look?.notesPrivate ?? ""
        selfRating = look?.selfRating
        coordinationRating = look?.coordinationRating
        colorRating = look?.colorRating
        wearRating = look?.wearRating
        existingLinks = entry?.linkedItems ?? []
    }

    func persist(in database: BeautyBoxDatabase) throws {
        let repository = GRDBLookRepository(database: database)
        let date = try LocalCalendarDate.pureDate(from: date)
        let ratings = try LookRatings(selfRating: selfRating, coordinationRating: coordinationRating,
                                      colorRating: colorRating, wearRating: wearRating)
        let privateNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
        if editing {
            _ = try repository.updateLook(
                id: id,
                input: UpdateLookInput(name: name, lookDate: date, style: style, scene: scene, ratings: ratings,
                                       tags: tags, notesPrivate: privateNotes, preserveTimingAndCover: true,
                                       itemChanges: LookItemChanges(addedItemIDs: addedItemIDs, removedSnapshotIDs: removedSnapshotIDs))
            )
        } else {
            let links = addedItemIDs.enumerated().map { LookItemLinkInput(productItemId: $0.element, stepOrder: $0.offset) }
            _ = try repository.createLook(CreateLookInput(id: id, name: name, lookDate: date, style: style, scene: scene,
                                                          ratings: ratings, tags: tags, notesPrivate: privateNotes, linkedItems: links))
        }
    }
}

private struct LookDiaryEditor: View {
    let model: LookDiaryModel
    let inventory: InventoryModel
    @State var draft: LookDiaryDraft
    @State private var pendingTag = ""
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("妆容名称", text: $draft.name)
                        .accessibilityIdentifier("lookName")
                    DatePicker("妆容日期", selection: $draft.date, displayedComponents: .date)
                        .environment(\.calendar, LocalCalendarDate.calendar)
                }
                Section("关联产品") {
                    NavigationLink {
                        LookItemPicker(entries: inventory.entries, alreadyLinked: Set(draft.retainedLinks.compactMap(\.productItemId)),
                                       selection: $draft.addedItemIDs)
                    } label: {
                        LabeledContent("选择妆容用到的实物", value: draft.addedItemIDs.isEmpty ? "" : "新增 \(draft.addedItemIDs.count) 件")
                    }
                    .accessibilityIdentifier("chooseLookItems")
                    ForEach(draft.retainedLinks, id: \.id) { link in
                        LookSnapshotLabel(link: link).swipeActions {
                            Button("移除关联", role: .destructive) { draft.removedSnapshotIDs.insert(link.id) }
                        }
                    }
                }
                Section("妆容风格") {
                    LookPresetField(text: $draft.style, prompt: "自定义风格",
                                    presets: ["清透通勤", "伪素颜", "约会温柔", "复古氛围", "纯欲淡颜", "欧美妆"])
                }
                Section("适用场景") {
                    LookPresetField(text: $draft.scene, prompt: "自定义场景",
                                    presets: ["日常通勤", "约会聚会", "周末出游", "重要场合", "居家试妆"])
                }
                Section("标签") {
                    HStack {
                        TextField("添加标签", text: $pendingTag).onSubmit(addTag)
                        Button("添加") { addTag() }.buttonStyle(.borderless)
                            .disabled(pendingTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    ForEach(draft.tags, id: \.self) { tag in
                        Text(tag).swipeActions {
                            Button("移除", role: .destructive) { draft.tags.removeAll { $0 == tag } }
                        }
                    }
                }
                Section("评分（选填）") {
                    LookRatingRow(title: "整体满意度", key: "self", rating: $draft.selfRating)
                    LookRatingRow(title: "妆容协调度", key: "coordination", rating: $draft.coordinationRating)
                    LookRatingRow(title: "色彩表现", key: "color", rating: $draft.colorRating)
                    LookRatingRow(title: "持妆表现", key: "wear", rating: $draft.wearRating)
                }
                Section("私人备注") {
                    TextField("记录想法", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("lookNotes")
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.editing ? "编辑妆容" : "新增妆容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(saving || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("saveLook")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func addTag() {
        let tag = pendingTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tag.isEmpty, !draft.tags.contains(tag) { draft.tags.append(tag) }
        pendingTag = ""
    }

    private func save() {
        addTag()
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                try await model.save(draft)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct LookSnapshotLabel: View {
    let link: LookProductItemRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(link.productNameSnapshot)
            let detail = [link.brandNameSnapshot, link.shadeSnapshot, link.categorySnapshot, link.specSnapshot]
                .compactMap { $0 }.joined(separator: " · ")
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
    }
}

struct LookItemPicker: View {
    let entries: [InventoryEntry]
    let alreadyLinked: Set<String>
    @Binding var selection: [String]
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    init(entries: [InventoryEntry], alreadyLinked: Set<String>, selection: Binding<[String]>) {
        self.entries = entries
        self.alreadyLinked = alreadyLinked
        _selection = selection
    }

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let products = entries.filter { entry in
            (term.isEmpty || [entry.name, entry.aggregate.category.name, entry.aggregate.brand?.name ?? ""]
                .contains { $0.localizedStandardContains(term) }) && entry.items.contains(where: isAvailable)
        }
        List {
            if products.isEmpty {
                ContentUnavailableView("没有符合条件的实物", systemImage: "shippingbox")
            }
            ForEach(products) { product in
                Section(product.name) {
                    itemRows(for: product)
                }
            }
        }
        .navigationTitle("选择实物")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }.accessibilityIdentifier("doneChoosingLookItems")
            }
        }
        .searchable(text: $search, prompt: "搜索产品、品牌或品类")
    }

    private func isAvailable(_ owned: OwnedItem) -> Bool {
        owned.record.archivedAt == nil && owned.item.lifecycleStatus.countsAsActiveOwned
    }

    @ViewBuilder
    private func itemRows(for product: InventoryEntry) -> some View {
        let available = product.items.filter(isAvailable)
        let numbers = Dictionary(uniqueKeysWithValues: product.items.enumerated().map { ($0.element.id, $0.offset + 1) })
        let unit = product.aggregate.category.defaultUnit
        if product.aggregate.product.category.isLensCategory {
            let pairing = LensConstraintValidator.summarizePairing(boxes: available.map(\.item))
            let pair = pairing.leftBoxes + pairing.rightBoxes
            if pairing.leftBoxes.count == 1, pairing.rightBoxes.count == 1 {
                let ids = pair.map(\.id).filter { !alreadyLinked.contains($0) }
                if !ids.isEmpty {
                    let selected = ids.allSatisfy { selection.contains($0) }
                    Button(selected ? "取消本对新选" : "选择左右眼一对") {
                        if selected { selection.removeAll { ids.contains($0) } }
                        else { selection.append(contentsOf: ids.filter { !selection.contains($0) }) }
                    }
                    .accessibilityIdentifier("chooseLookLensPair")
                }
            }
            ForEach(pair + pairing.bothBoxes + pairing.unspecifiedBoxes) { item in
                row(item, number: numbers[item.id, default: 1], unit: unit, isLens: true)
            }
        } else {
            ForEach(available) { owned in
                row(owned.item, number: numbers[owned.id, default: 1], unit: unit, isLens: false)
            }
        }
    }

    private func row(_ item: ProductItem, number: Int, unit: String, isLens: Bool) -> some View {
        let linked = alreadyLinked.contains(item.id)
        let selected = linked || selection.contains(item.id)
        let lens = isLens ? [item.lensEyeSide?.displayName ?? "未指定", item.lensPower, item.batchCode] : []
        let detail = (lens + [item.packagingExpDate.map { "包装到期 \($0.isoString)" }]).compactMap { $0 }.joined(separator: " · ")
        return Button {
            if selected { selection.removeAll { $0 == item.id } }
            else { selection.append(item.id) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("第 \(number) \(unit)")
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .disabled(linked)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("lookItem-\(number)")
    }
}

private struct LookPresetField: View {
    @Binding var text: String
    let prompt: String
    let presets: [String]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { preset in
                    Button { text = text == preset ? "" : preset } label: {
                        Text(preset).font(.subheadline)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(text == preset ? DesignTokens.rose.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(text == preset ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        TextField(prompt, text: $text)
    }
}

private struct LookRatingRow: View {
    let title: String
    let key: String
    @Binding var rating: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { score in
                    Button { rating = rating == score ? nil : score } label: {
                        Image(systemName: (rating ?? 0) >= score ? "star.fill" : "star")
                            .frame(width: 37, height: 42)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(title) \(score) 星")
                    .accessibilityAddTraits(rating == score ? .isSelected : [])
                    .accessibilityIdentifier("lookRating-\(key)-\(score)")
                }
                if rating != nil {
                    Button("清除") { rating = nil }.buttonStyle(.borderless)
                }
            }
        }
    }
}

enum LocalCalendarDate {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func date(from value: String) -> Date? {
        guard let date = try? PureDate(isoString: value) else { return nil }
        return calendar.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: 12))
    }

    static func pureDate(from value: Date) throws -> PureDate {
        let parts = calendar.dateComponents([.year, .month, .day], from: value)
        return try PureDate(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }
}
