import SwiftUI
import BeautyBoxPersistence

@main
struct BeautyBoxApp: App {
    @State private var entitlement = EntitlementService()
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: InventoryModel?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var recovery: BackupRecoveryRequired?
    @State private var pendingChoice: BackupRecoveryOption?
    @State private var confirmedChoice: String?

    var body: some Scene {
        WindowGroup {
            Group {
                if let model {
                    BeautyBoxTabs(model: model)
                } else if let recovery {
                    NavigationStack {
                        List {
                            Section {
                                Text(recovery.localizedDescription)
                                ForEach(recovery.options) { option in
                                    Button {
                                        pendingChoice = option
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(option.isOriginal ? "最初的本机资料" : "本机恢复副本")
                                            if let date = option.modifiedAt {
                                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                                    .font(.caption)
                                            }
                                            Text("\(option.productCount) 款产品 · \(option.lookCount) 篇妆容 · \(option.photoCount) 张照片")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            Button("重新检查") { attempt += 1 }
                        }
                        .navigationTitle("打开本机资料")
                    }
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
            .alert("打开这份资料？", isPresented: Binding(
                get: { pendingChoice != nil },
                set: { if !$0 { pendingChoice = nil } }
            ), presenting: pendingChoice) { option in
                Button("确认打开") {
                    confirmedChoice = option.id
                    attempt += 1
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("妆匣会使用这份资料，其他本机副本会保留。")
            }
            .task { await entitlement.observeTransactions() }
            .task(id: scenePhase) {
                if scenePhase == .active { await entitlement.refresh() }
            }
            .task(id: attempt) {
                guard model == nil else { return }
                failure = nil
                recovery = nil
                let choice = confirmedChoice
                confirmedChoice = nil
                do {
                    let services = try await Task.detached {
                        try AppStorageServices.open(recovering: choice)
                    }.value
                    let inventory = InventoryModel(services: services)
                    try await inventory.reload()
                    model = inventory
                    await inventory.maintainTrash()
                    if let notice = services.restoreNotice { inventory.message = notice }
                } catch let error as BackupRecoveryRequired {
                    recovery = error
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

    static func open(recovering choice: String? = nil) throws -> Self {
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
        if let choice {
            try activation.selectRecoveryOption(id: choice, migrations: migrations)
        }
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
