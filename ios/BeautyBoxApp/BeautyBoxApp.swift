import SwiftUI
#if DEBUG && targetEnvironment(simulator)
import BeautyBoxCore
#endif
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
                                    .accessibilityIdentifier(option.isOriginal ? "recoveryOriginal" : "recoveryCopy")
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
                        try await AppStorageServices.open(recovering: choice)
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

    static func open(recovering choice: String? = nil) async throws -> Self {
        let fm = FileManager.default
        var directory = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true).appendingPathComponent("BeautyBox", isDirectory: true)
        #if DEBUG && targetEnvironment(simulator)
        let fixtureID = ProcessInfo.processInfo.environment["BEAUTYBOX_RECOVERY_FIXTURE"].flatMap(UUID.init(uuidString:))
        if let fixtureID {
            directory = fm.temporaryDirectory.appendingPathComponent("BeautyBox-Recovery-" + fixtureID.uuidString,
                                                                     isDirectory: true)
        }
        #endif
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let migrations = [try SQLMigrationLoader.loadV1Migration(databaseDirectory: resources)]
        let activation = BackupActivation(root: directory)
        #if DEBUG && targetEnvironment(simulator)
        if fixtureID != nil, choice == nil {
            try await prepareRecoveryFixture(directory: directory, activation: activation, migrations: migrations)
        }
        #endif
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

    #if DEBUG && targetEnvironment(simulator)
    private static func prepareRecoveryFixture(
        directory: URL, activation: BackupActivation, migrations: [SQLMigrationStep]
    ) async throws {
        let mode = ProcessInfo.processInfo.environment["BEAUTYBOX_RECOVERY_FIXTURE_MODE"]
        let marker = directory.appendingPathComponent("dataset-selection.json")
        switch mode {
        case "seed-and-damage":
            let (database, _, _) = try activation.open(migrations: migrations)
            let repo = GRDBProductRepository(database: database)
            let productID = "recovery-fixture-product"
            let category = "cat-seed-l3_mk_lip_stick"
            let item = try ProductItem(id: "recovery-fixture-item", productId: productID)
            _ = try repo.createProduct(.init(id: productID, categoryId: category, editedName: "Recovery Snapshot"),
                                       firstItem: .init(item: item), today: InventoryModel.today())
            let mediaDirectory = directory.appendingPathComponent("Media", isDirectory: true)
            let media = ProductMediaStore(database: database, directory: mediaDirectory)
            // Synthetic PNG used by the MediaStore regression tests.
            guard let photo = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAyAAAAABCAIAAACpCl0xAAAAGUlEQVR4nO3BMQEAAADCoPVPbQlPoAAAuBoJYQABGwFq2wAAAABJRU5ErkJggg==")
            else { throw CocoaError(.fileReadCorruptFile) }
            try await media.replaceCover(productId: productID, imageData: photo)
            let archive = directory.appendingPathComponent("fixture.beautyboxbackup")
            let backup = BackupService(database: database, mediaDirectory: mediaDirectory, appVersion: "1")
            _ = try backup.create(at: archive)
            let staged = try activation.prepare(archive, migrations: migrations)
            _ = try repo.updateProduct(id: productID, input: .init(categoryId: category, editedName: "Recovery Original"))
            try activation.schedule(staged)
            _ = try activation.open(migrations: migrations)
            try Data("{".utf8).write(to: marker, options: .atomic)
        case "remove-index":
            try FileManager.default.removeItem(at: marker)
        default:
            break
        }
    }
    #endif
}
