import Foundation
import BeautyBoxCore
import Testing
import ZIPFoundation
@testable import BeautyBoxPersistence

struct BackupTests {
    private struct Fixture {
        let root: URL
        let activation: BackupActivation
        let migrations: [SQLMigrationStep]
        let backup: URL

        func checkOriginal() async throws {
            let current = try activation.open(migrations: migrations)
            #expect(current.directory == root)
            let repo = GRDBProductRepository(database: current.database)
            #expect(try repo.fetchProduct(id: "sample")?.product.name == "现场记录")
            let media = ProductMediaStore(database: current.database, directory: root.appendingPathComponent("Media"))
            let photo = try #require(try await media.coverURL(productId: "sample", thumbnail: false))
            #expect(try Data(contentsOf: photo) == Data([1, 2]))
        }
    }

    private func fixture(in root: URL) async throws -> Fixture {
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let activation = BackupActivation(root: root)
        let db = try activation.open(migrations: [v1]).database
        let repo = GRDBProductRepository(database: db)
        let category = "cat-seed-l3_mk_lip_stick"
        _ = try repo.createProduct(.init(id: "sample", categoryId: category, editedName: "备份记录"))
        let mediaDirectory = root.appendingPathComponent("Media")
        let media = ProductMediaStore(database: db, directory: mediaDirectory)
        try await media.installCover(productId: "sample", original: Data([1, 2]), thumbnail: Data([3]))
        let backup = root.appendingPathComponent("fixture.beautyboxbackup")
        _ = try BackupService(database: db, mediaDirectory: mediaDirectory, appVersion: "1").create(at: backup)
        _ = try repo.updateProduct(id: "sample", input: .init(categoryId: category, editedName: "现场记录"))
        return Fixture(root: root, activation: activation, migrations: [v1], backup: backup)
    }

    @Test(arguments: ["missing-photo", "corrupt-photo"])
    func rejectsDamagedArchiveWithoutChangingLiveData(damage: String) async throws {
        let (root, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await fixture(in: root)
        let archive = try Archive(url: fixture.backup, accessMode: .update)
        let photo = try #require(archive.first { $0.path.hasPrefix("Media/") })
        try archive.remove(photo)
        if damage == "corrupt-photo" {
            let corrupt = Data(repeating: 0, count: Int(photo.uncompressedSize))
            try archive.addEntry(with: photo.path, type: .file, uncompressedSize: Int64(corrupt.count)) { offset, size in
                corrupt.subdata(in: Int(offset)..<(Int(offset) + size))
            }
        }
        #expect(throws: BackupError.invalidArchive) {
            _ = try fixture.activation.prepare(fixture.backup, migrations: fixture.migrations)
        }
        let staged = root.appendingPathComponent("Datasets")
        #expect(try FileManager.default.contentsOfDirectory(atPath: staged.path).isEmpty)
        try await fixture.checkOriginal()
    }

    @Test func rejectsRestoreWhenCapacityIsInsufficient() async throws {
        let (root, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await fixture(in: root)
        let stage = root.appendingPathComponent("stage")
        #expect(throws: BackupError.insufficientSpace) {
            _ = try BackupService.prepareRestore(from: fixture.backup, to: stage, migrations: fixture.migrations) { _ in 1 }
        }
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        try await fixture.checkOriginal()
    }

    @Test(arguments: ["damaged-marker", "missing-media", "missing-database"])
    func interruptedRestoreReopensLiveData(damage: String) async throws {
        let (root, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await fixture(in: root)
        let staged = try fixture.activation.prepare(fixture.backup, migrations: fixture.migrations)
        try fixture.activation.schedule(staged)
        let marker = root.appendingPathComponent("pending-restore.json")
        let candidate = root.appendingPathComponent("Datasets").appendingPathComponent(staged.generation)
        switch damage {
        case "damaged-marker":
            try Data("{".utf8).write(to: marker)
        case "missing-media":
            try FileManager.default.removeItem(at: candidate.appendingPathComponent("Media"))
        default:
            try FileManager.default.removeItem(at: candidate.appendingPathComponent("BeautyBox.sqlite"))
        }
        let fellBack = try fixture.activation.open(migrations: fixture.migrations)
        #expect(fellBack.notice != nil)
        #expect(fellBack.directory == root)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        try await fixture.checkOriginal()
    }

    @Test func repeatedRestorePreservesTheLatestSafetyPointAndEarlierDatasets() async throws {
        let (root, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await fixture(in: root)
        let activation = fixture.activation
        let versions = root.appendingPathComponent("Datasets")
        let first = try activation.prepare(fixture.backup, migrations: fixture.migrations)
        try activation.schedule(first)
        let afterFirst = try activation.open(migrations: fixture.migrations)
        #expect(afterFirst.directory.lastPathComponent == first.generation)
        let repo = GRDBProductRepository(database: afterFirst.database)
        _ = try repo.updateProduct(id: "sample", input: .init(
            categoryId: "cat-seed-l3_mk_lip_stick", editedName: "第一次恢复后编辑"
        ))

        let second = try activation.prepare(fixture.backup, migrations: fixture.migrations)
        let abandoned = try activation.prepare(fixture.backup, migrations: fixture.migrations)
        try activation.schedule(second)
        let afterSecond = try activation.open(migrations: fixture.migrations)
        #expect(afterSecond.directory.lastPathComponent == second.generation)

        // Simulate termination after the durable selection write and before pending-marker cleanup.
        try activation.schedule(second)
        let resumed = try activation.open(migrations: fixture.migrations)
        #expect(resumed.directory == afterSecond.directory)
        try activation.scheduleSafetyPoint()
        let rolledBack = try activation.open(migrations: fixture.migrations)
        #expect(rolledBack.directory == afterFirst.directory)
        #expect(try GRDBProductRepository(database: rolledBack.database).fetchProduct(id: "sample")?.product.name == "第一次恢复后编辑")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("BeautyBox.sqlite").path))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: versions.path)) ==
                [first.generation, second.generation, abandoned.generation])
        try activation.discard(first)
        try activation.discard(second)
        #expect(FileManager.default.fileExists(atPath: afterFirst.directory.path))
        #expect(FileManager.default.fileExists(atPath: afterSecond.directory.path))
    }

    @Test(arguments: ["damaged-index", "missing-index", "unreadable-active-copy"])
    func opensVerifiedLocalCopyOnlyAfterExplicitRecoveryChoice(damage: String) async throws {
        let (root, _) = try TestSupport.makeTempSQLitePath()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let fixture = try await fixture(in: root)
        let staged = try fixture.activation.prepare(fixture.backup, migrations: fixture.migrations)
        try fixture.activation.schedule(staged)
        let active = try fixture.activation.open(migrations: fixture.migrations)
        try active.database.dbQueue.close()
        let marker = root.appendingPathComponent("dataset-selection.json")
        let databaseFile = active.directory.appendingPathComponent("BeautyBox.sqlite")
        let previousState = try Data(contentsOf: marker)
        let movedDatabase = active.directory.appendingPathComponent("retained.sqlite")
        switch damage {
        case "damaged-index":
            try Data("{".utf8).write(to: marker)
        case "missing-index":
            try manager.removeItem(at: marker)
        default:
            try manager.moveItem(at: databaseFile, to: movedDatabase)
        }

        let options: [BackupRecoveryOption]
        do {
            _ = try fixture.activation.open(migrations: fixture.migrations)
            Issue.record("A damaged selection must require the user's recovery choice")
            return
        } catch let error as BackupRecoveryRequired {
            options = error.options
        }
        let originalOption = options.first(where: \.isOriginal)
        let original = try #require(originalOption)
        #expect(original.productCount == 1)
        #expect(original.photoCount == 1)
        switch damage {
        case "damaged-index":
            #expect(try Data(contentsOf: marker) == Data("{".utf8))
        case "missing-index":
            #expect(!manager.fileExists(atPath: marker.path))
        default:
            #expect(try Data(contentsOf: marker) == previousState)
            #expect(!options.contains { $0.id == staged.generation })
            #expect(manager.fileExists(atPath: movedDatabase.path))
        }

        let choice = damage == "unreadable-active-copy" ? original.id : staged.generation
        try fixture.activation.selectRecoveryOption(id: choice, migrations: fixture.migrations)
        let restored = try fixture.activation.open(migrations: fixture.migrations)
        #expect(restored.directory == (choice == original.id ? root : active.directory))
        let expected = choice == original.id ? "现场记录" : "备份记录"
        #expect(try GRDBProductRepository(database: restored.database).fetchProduct(id: "sample")?.product.name == expected)
        let media = ProductMediaStore(database: restored.database, directory: restored.directory.appendingPathComponent("Media"))
        let photo = try #require(try await media.coverURL(productId: "sample", thumbnail: false))
        #expect(try Data(contentsOf: photo) == Data([1, 2]))
        #expect(manager.fileExists(atPath: root.appendingPathComponent("BeautyBox.sqlite").path))
        #expect(manager.fileExists(atPath: active.directory.path))
    }

    @Test func snapshotRestoresWithoutOverwritingOriginalAndExports() async throws {
        let (directory, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: directory) }
        let migration = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        let activation = BackupActivation(root: directory)
        let (db, _, _) = try activation.open(migrations: [migration])
        let repo = GRDBProductRepository(database: db)
        let category = "cat-seed-l3_mk_lip_stick"
        let media = ProductMediaStore(database: db, directory: directory.appendingPathComponent("Media"))
        _ = try repo.createProduct(.init(id: "backup-product", categoryId: category, editedName: "备份中的名字"))
        try await media.installCover(productId: "backup-product", original: Data([1, 2]), thumbnail: Data([3]))
        let service = BackupService(database: db, mediaDirectory: directory.appendingPathComponent("Media"), appVersion: "1")
        let file = directory.appendingPathComponent("copy.beautyboxbackup")
        let manifest = try service.create(at: file)
        #expect(manifest.mediaCount == 2)
        #expect(try service.estimatedBackupBytes() >= manifest.totalBytes)
        let staged = try activation.prepare(file, migrations: [migration])
        #expect(staged.manifest == manifest)
        _ = try repo.updateProduct(id: "backup-product", input: .init(categoryId: category, editedName: "恢复前仍在使用"))
        try activation.schedule(staged)
        #expect(try repo.fetchProduct(id: "backup-product")?.product.name == "恢复前仍在使用")
        let restored = try activation.open(migrations: [migration])
        #expect(try GRDBProductRepository(database: restored.database).fetchProduct(id: "backup-product")?.product.name == "备份中的名字")
        let restoredMedia = ProductMediaStore(database: restored.database, directory: restored.directory.appendingPathComponent("Media"))
        let photo = try #require(try await restoredMedia.coverURL(productId: "backup-product", thumbnail: false))
        #expect(try Data(contentsOf: photo) == Data([1, 2]))
        #expect(try activation.hasSafetyPoint())
        try activation.scheduleSafetyPoint()
        let recovered = try activation.open(migrations: [migration])
        #expect(try GRDBProductRepository(database: recovered.database).fetchProduct(id: "backup-product")?.product.name == "恢复前仍在使用")
        for (format, name) in [(DataExportFormat.json, "records.json"), (.csvZIP, "tables.zip"), (.photoZIP, "photos.zip")] {
            let output = directory.appendingPathComponent(name)
            try service.export(format, to: output)
            #expect(try Data(contentsOf: output).count > 0)
        }
        let output = directory.appendingPathComponent("records.json")
        let decoded = try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any]
        #expect(decoded?["tables"] != nil)
    }

    @Test func invalidArchivesCannotWriteOverExistingDirectory() throws {
        let (directory, _) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("invalid.beautyboxbackup")
        try Data([1, 2, 3]).write(to: file)
        let v1 = try SQLMigrationLoader.loadV1Migration(databaseDirectory: TestSupport.databaseDirectoryURL)
        #expect(throws: BackupError.invalidArchive) {
            _ = try BackupService.prepareRestore(from: file, to: directory, migrations: [v1])
        }
        let stage = directory.appendingPathComponent("stage")
        #expect(throws: (any Error).self) {
            _ = try BackupService.prepareRestore(from: file, to: stage, migrations: [v1])
        }
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}
