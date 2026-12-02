import SwiftUI
import BeautyBoxPersistence

@main
struct BeautyBoxApp: App {
    @State private var entitlement = EntitlementService()
    @Environment(\.scenePhase) private var scenePhase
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
            .environment(entitlement)
            .task { await entitlement.observeTransactions() }
            .task(id: scenePhase) {
                if scenePhase == .active { await entitlement.refresh() }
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
                    await inventory.maintainTrash()
                    if let notice = services.restoreNotice { inventory.message = notice }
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
    let backup: BackupService
    let activation: BackupActivation
    let transfers: TemporaryTransferFiles
    let migrations: [SQLMigrationStep]
    let restoreNotice: String?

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
        let migrations = [try SQLMigrationLoader.loadV1Migration(databaseDirectory: resources)]
        let activation = BackupActivation(root: directory)
        let (database, activeDirectory, notice) = try activation.open(migrations: migrations)
        let transfers = TemporaryTransferFiles(in: fm.temporaryDirectory)
        try? transfers.discardAbandonedFiles()
        let mediaURL = activeDirectory.appendingPathComponent("Media", isDirectory: true)
        let media = ProductMediaStore(database: database, directory: mediaURL)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        return Self(database: database, media: media,
                    backup: BackupService(database: database, mediaDirectory: mediaURL, appVersion: version),
                    activation: activation, transfers: transfers, migrations: migrations, restoreNotice: notice)
    }
}
