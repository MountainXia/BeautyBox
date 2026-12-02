import Foundation
import BeautyBoxCore
import Testing
@testable import BeautyBoxPersistence

struct BackupTests {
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
