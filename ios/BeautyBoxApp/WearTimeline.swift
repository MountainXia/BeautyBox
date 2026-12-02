import SwiftUI
import PhotosUI
import BeautyBoxPersistence

struct WearTimeline: View {
    let lookID: String
    let services: AppStorageServices
    @State private var reviews: [WearReviewRecord] = []
    @State private var adding = false
    @State private var loading = true
    @State private var failure: String?

    init(lookID: String, services: AppStorageServices) {
        self.lookID = lookID
        self.services = services
    }

    var body: some View {
        List {
            if let failure { Text(failure).foregroundStyle(.red) }
            if loading { ProgressView("正在加载") }
            if !loading, reviews.isEmpty, failure == nil {
                ContentUnavailableView("还没有持妆记录", systemImage: "clock")
            }
            ForEach(reviews) { review in
                Section(review.timepoint == .custom ? "\(review.minutes) 分钟" : review.timepoint.title) {
                    if let date = ISO8601DateFormatter().date(from: review.capturedAt) {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }
                    if let value = review.rating { LabeledContent("持妆评分", value: "\(value) 星") }
                    if let value = review.makeupLoss { LabeledContent("脱妆", value: "\(value) / 4") }
                    if let value = review.oxidation { LabeledContent("暗沉", value: "\(value) / 4") }
                    if let value = review.oil { LabeledContent("出油", value: "\(value) / 4") }
                    if let notes = review.notes { Text(notes) }
                    if let assetID = review.assetID { StoredPhotoPreview(media: services.media, id: assetID, title: "持妆照片") }
                }
            }
        }
        .navigationTitle("持妆时间线")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("添加持妆记录", systemImage: "plus") }
                    .accessibilityIdentifier("addWearReview")
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $adding) {
            WearReviewEditor(lookID: lookID, media: services.media) { await reload() }
        }
    }

    private func reload() async {
        let database = services.database
        do {
            reviews = try await Task.detached { try GRDBWearReviewRepository(database: database).list(lookID: lookID) }.value
            failure = nil
        } catch { failure = error.localizedDescription }
        loading = false
    }
}

struct StoredPhotoPreview: View {
    let media: ProductMediaStore
    let id: String
    let title: String
    @State private var photo: URL?
    @State private var thumbnail: URL?
    @State private var showing = false

    init(media: ProductMediaStore, id: String, title: String) {
        self.media = media
        self.id = id
        self.title = title
    }

    var body: some View {
        if let thumbnail {
            Button("查看\(title)", systemImage: "photo") { showing = true }
                .sheet(isPresented: $showing) {
                    if let photo { LocalPhotoViewer(url: photo, title: title) }
                }
            localPhoto(thumbnail, scaledToFit: true).frame(maxHeight: 200)
        } else {
            Label(title, systemImage: "photo")
                .task(id: id) {
                    photo = try? await media.assetURL(id: id)
                    thumbnail = try? await media.assetURL(id: id, thumbnail: true)
                }
        }
    }
}

private struct WearReviewEditor: View {
    let lookID: String
    let media: ProductMediaStore
    let didSave: () async -> Void
    @State private var timepoint = WearTimepoint.h2
    @State private var date = Date()
    @State private var customMinutes = ""
    @State private var makeupLoss: Int?
    @State private var oxidation: Int?
    @State private var oil: Int?
    @State private var rating: Int?
    @State private var notes = ""
    @State private var photo: PhotosPickerItem?
    @State private var capturedPhoto: Data?
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("时间点", selection: $timepoint) {
                        ForEach(WearTimepoint.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if timepoint == .custom {
                        TextField("完妆后分钟数", text: $customMinutes).keyboardType(.numberPad)
                    }
                    DatePicker("记录时间", selection: $date)
                }
                Section("持妆观察") {
                    levels("脱妆", selection: $makeupLoss)
                    levels("暗沉", selection: $oxidation)
                    levels("出油", selection: $oil)
                    Picker("持妆评分", selection: $rating) {
                        Text("未评分").tag(nil as Int?)
                        ForEach(1...5, id: \.self) { Text("\($0) 星").tag(Optional($0)) }
                    }
                    TextField("私人备注", text: $notes, axis: .vertical)
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(photo == nil && capturedPhoto == nil ? "选择持妆照片" : "更换持妆照片", systemImage: "photo")
                }
                .onChange(of: photo) { _, selected in
                    if selected != nil { capturedPhoto = nil }
                }
                CameraPhotoButton(title: "拍摄持妆照片") { bytes in
                    photo = nil
                    capturedPhoto = bytes
                }
                if photo != nil || capturedPhoto != nil {
                    Button("移除选中的照片") { photo = nil; capturedPhoto = nil }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("添加持妆记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving).accessibilityIdentifier("saveWearReview")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func levels(_ title: String, selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("未记录").tag(nil as Int?)
            ForEach(0...4, id: \.self) { Text("\($0) / 4").tag(Optional($0)) }
        }
    }

    private func save() {
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                var bytes = capturedPhoto
                if let photo {
                    guard let selected = try await photo.loadTransferable(type: Data.self) else {
                        throw ProductMediaError.invalidImage
                    }
                    bytes = selected
                }
                let input = WearReviewInput(lookID: lookID, capturedAt: date, timepoint: timepoint,
                                            customMinutes: Int(customMinutes.trimmingCharacters(in: .whitespacesAndNewlines)),
                                            makeupLoss: makeupLoss, oxidation: oxidation, oil: oil, rating: rating, notes: notes)
                try await media.addWearReview(input, imageData: bytes)
                await didSave()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
