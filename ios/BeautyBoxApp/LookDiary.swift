import SwiftUI
import BeautyBoxCore
import BeautyBoxPersistence

@MainActor
struct LookDiaryTab: View {
    @State private var model: LookDiaryModel
    @State private var editor: LookDiaryDraft?

    init(database: BeautyBoxDatabase) {
        _model = State(initialValue: LookDiaryModel(database: database))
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
                    LookDiaryDetail(entry: entry) { editor = LookDiaryDraft(entry: entry) }
                } else {
                    ContentUnavailableView("无法找到妆容记录", systemImage: "paintbrush")
                }
            }
            .refreshable { await model.reload() }
        }
        .task { await model.reload() }
        .sheet(item: $editor) { draft in LookDiaryEditor(model: model, draft: draft) }
    }
}

@MainActor @Observable
private final class LookDiaryModel {
    let database: BeautyBoxDatabase
    private(set) var looks: [LookAggregate] = []
    private(set) var loading = true
    private(set) var message: String?
    private var generation = 0

    init(database: BeautyBoxDatabase) { self.database = database }

    func reload() async {
        generation += 1
        let ticket = generation
        let db = database
        do {
            let saved = try await Task.detached { try GRDBLookRepository(database: db).listActiveLooks() }.value
            guard ticket == generation else { return }
            looks = saved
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
}

private struct LookDiaryDetail: View {
    let entry: LookAggregate
    let edit: () -> Void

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
                        VStack(alignment: .leading, spacing: 4) {
                            Text(link.productNameSnapshot)
                            let detail = [link.brandNameSnapshot, link.shadeSnapshot, link.categorySnapshot, link.specSnapshot]
                                .compactMap { $0 }.joined(separator: " · ")
                            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .navigationTitle("妆容详情")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("编辑", action: edit).accessibilityIdentifier("editLook")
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

    init(entry: LookAggregate? = nil) {
        let look = entry?.look
        id = look?.id ?? UUID().uuidString.lowercased()
        editing = look != nil
        name = look?.name ?? ""
        date = look.flatMap { LookDiaryDate.date(from: $0.lookDate) } ?? Date()
        style = look?.style ?? ""
        scene = look?.scene ?? ""
        tags = entry?.tags ?? []
        notes = look?.notesPrivate ?? ""
        selfRating = look?.selfRating
        coordinationRating = look?.coordinationRating
        colorRating = look?.colorRating
        wearRating = look?.wearRating
    }

    func persist(in database: BeautyBoxDatabase) throws {
        let repository = GRDBLookRepository(database: database)
        let date = try LookDiaryDate.pureDate(from: date)
        let ratings = try LookRatings(selfRating: selfRating, coordinationRating: coordinationRating,
                                      colorRating: colorRating, wearRating: wearRating)
        let privateNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
        if editing {
            _ = try repository.updateLook(
                id: id,
                input: UpdateLookInput(name: name, lookDate: date, style: style, scene: scene, ratings: ratings,
                                       tags: tags, notesPrivate: privateNotes, preserveTimingAndCover: true)
            )
        } else {
            _ = try repository.createLook(CreateLookInput(id: id, name: name, lookDate: date, style: style, scene: scene,
                                                          ratings: ratings, tags: tags, notesPrivate: privateNotes))
        }
    }
}

private struct LookDiaryEditor: View {
    let model: LookDiaryModel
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
                        .environment(\.calendar, LookDiaryDate.calendar)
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

private enum LookDiaryDate {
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
