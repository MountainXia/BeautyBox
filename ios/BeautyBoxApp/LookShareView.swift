import SwiftUI
import UIKit
import BeautyBoxPersistence

struct LookShareView: View {
    let entry: LookAggregate
    let services: AppStorageServices
    @State private var kind = ShareCardKind.look
    @State private var fields: LookShareFields = [.name, .date]
    @State private var reviews: [WearReviewRecord] = []
    @State private var reviewID: String?
    @State private var image: UIImage?
    @State private var file: URL?
    @State private var busy = false
    @State private var visible = false
    @State private var failure: String?

    init(entry: LookAggregate, services: AppStorageServices) {
        self.entry = entry
        self.services = services
    }

    var body: some View {
        Form {
            Section("卡片样式") {
                Picker("样式", selection: $kind) {
                    ForEach(ShareCardKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if kind == .wear {
                    Picker("持妆时间点", selection: $reviewID) {
                        Text("请选择").tag(nil as String?)
                        ForEach(reviews) { review in
                            let time = review.timepoint == .custom ? "\(review.minutes) 分钟" : review.timepoint.title
                            Text(time + " · " + String(review.capturedAt.prefix(10))).tag(Optional(review.id))
                        }
                    }
                }
            }
            Section("选择分享内容") {
                field("妆容名称", .name)
                field("妆容日期", .date)
                field("风格和场景", .styleAndScene)
                field(kind == .wear ? "持妆评分" : "整体自评", .rating)
                field("产品品牌、名称与色号", .products)
                field(kind == .wear ? "持妆照片" : "妆容主照", .photo)
            }
            Button("生成分享图片") { generate() }
                .disabled(kind == .wear && reviewID == nil)
                .accessibilityIdentifier("generateLookShare")
            if let failure { Text(failure).foregroundStyle(.red) }
            if let image, let file {
                Section("分享预览") {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("生成的分享图片")
                        .accessibilityIdentifier("lookSharePreview")
                    ShareLink(item: file) { Label("分享图片", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("shareLookImage")
                }
            }
        }
        .disabled(busy)
        .navigationTitle("分享图片")
        .task {
            let db = services.database
            let id = entry.look.id
            do {
                reviews = try await Task.detached { try GRDBWearReviewRepository(database: db).list(lookID: id) }.value
                reviewID = reviews.last?.id
            } catch {
                if kind == .wear { failure = error.localizedDescription }
            }
        }
        .onChange(of: kind) { _, _ in clearImage() }
        .onChange(of: fields) { _, _ in clearImage() }
        .onChange(of: reviewID) { _, _ in clearImage() }
        .onAppear { visible = true }
        .onDisappear { visible = false; clearImage() }
    }

    private func field(_ title: String, _ flag: LookShareFields) -> some View {
        Toggle(title, isOn: Binding(get: { fields.contains(flag) }, set: { value in
            if value { fields.insert(flag) }
            else { fields.remove(flag) }
        }))
    }

    private func generate() {
        clearImage()
        failure = nil
        busy = true
        let model = LookShareCard(entry: entry, kind: kind, fields: fields, wear: reviews.first(where: { $0.id == reviewID }))
        Task {
            defer { busy = false }
            do {
                var photo: UIImage?
                if let id = model.assetID {
                    guard let url = try await services.media.assetURL(id: id),
                          let available = UIImage(contentsOfFile: url.path) else {
                        throw ShareImageError.photoUnavailable
                    }
                    photo = available
                }
                guard visible else { return }
                let renderer = ImageRenderer(content: RenderedLookShareCard(card: model, photo: photo))
                renderer.scale = 1.5
                guard let rendered = renderer.uiImage, let png = rendered.pngData() else { throw ShareImageError.renderFailed }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let url = folder.appendingPathComponent("BeautyBox-Share.png")
                do { try png.write(to: url, options: .atomic) }
                catch {
                    try? FileManager.default.removeItem(at: folder)
                    throw error
                }
                file = url
                image = rendered
            } catch { failure = error.localizedDescription }
        }
    }

    private func clearImage() {
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        file = nil
        image = nil
    }
}

private struct RenderedLookShareCard: View {
    let card: LookShareCard
    let photo: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(card.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(DesignTokens.rose)
            if let name = card.lookName { Text(name).font(.system(size: 34, weight: .bold)).fixedSize(horizontal: false, vertical: true) }
            let metadata = [card.date, card.style, card.scene, card.wearTime].compactMap { $0 }.joined(separator: " · ")
            if !metadata.isEmpty { Text(metadata).font(.system(size: 18)) }
            if let rating = card.rating { Text("\(rating) / 5 星").font(.system(size: 17, weight: .medium)) }
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
                    .frame(maxWidth: 512, maxHeight: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            ForEach(card.products.indices, id: \.self) { index in
                let product = card.products[index]
                Divider()
                Text([product.brand, product.name, product.shade].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 19))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Color(red: 0.16, green: 0.12, blue: 0.13))
        .padding(36)
        .frame(width: 584, alignment: .leading)
        .background(Color(red: 1, green: 0.965, blue: 0.951))
        .environment(\.colorScheme, .light)
    }
}

private enum ShareImageError: Error, LocalizedError {
    case renderFailed, photoUnavailable
    var errorDescription: String? {
        switch self {
        case .renderFailed: "无法生成分享图片。"
        case .photoUnavailable: "选中的照片无法读取，请取消勾选照片后再试。"
        }
    }
}
