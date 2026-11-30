import SwiftUI
import BeautyBoxPersistence

@main
struct BeautyBoxApp: App {
    @State private var model: InventoryModel?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some Scene {
        WindowGroup {
            Group {
                if let model {
                    BeautyBoxTabs(model: model)
                } else if let failure {
                    ContentUnavailableView {
                        Label("无法打开妆匣", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("重试") { attempt += 1 }
                    }
                } else {
                    ProgressView("正在打开妆匣")
                }
            }
            .task(id: attempt) {
                guard model == nil else { return }
                failure = nil
                do {
                    let services = try await Task.detached {
                        try AppStorageServices.open()
                    }.value
                    let inventory = InventoryModel(services: services)
                    try await inventory.reload()
                    model = inventory
                    do {
                        try await services.media.reconcile()
                    } catch {
                        inventory.message = "照片整理未完成，可在下次启动时重试。"
                    }
                } catch {
                    failure = error.localizedDescription
                }
            }
        }
    }
}

struct AppStorageServices: Sendable {
    let database: BeautyBoxDatabase
    let media: ProductMediaStore

    static func open() throws -> Self {
        let fm = FileManager.default
        var directory = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true).appendingPathComponent("BeautyBox", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let databaseURL = directory.appendingPathComponent("BeautyBox.sqlite")
        let mediaURL = directory.appendingPathComponent("Media", isDirectory: true)
        if !fm.fileExists(atPath: databaseURL.path) {
            do {
                let existingMedia = try fm.contentsOfDirectory(atPath: mediaURL.path)
                if !existingMedia.isEmpty { throw AppStorageError.missingDatabase }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // A fresh install has neither a database nor a media directory.
            }
        }
        let database = try BeautyBoxDatabase.openV1(atPath: databaseURL.path,
                                                     databaseDirectory: resources)
        let media = ProductMediaStore(database: database, directory: mediaURL)
        return Self(database: database, media: media)
    }
}


private enum AppStorageError: LocalizedError {
    case missingDatabase

    var errorDescription: String? {
        "本机数据库缺失，照片已保留。请恢复数据库后重试。"
    }
}
