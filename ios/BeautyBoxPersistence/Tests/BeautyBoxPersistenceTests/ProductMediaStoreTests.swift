import Foundation
import BeautyBoxCore
import GRDB
#if canImport(ImageIO)
import ImageIO
#endif
import Testing
@testable import BeautyBoxPersistence

@Suite("封面文件、事务与清理重试")
struct ProductMediaStoreTests {
    @Test func wearReviewPersistsItsPhotoAndRejectsInvalidCustomTime() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let media = ProductMediaStore(database: db, directory: dir.appendingPathComponent("Media"))
        let reviews = GRDBWearReviewRepository(database: db)
        let date = try PureDate(isoString: "2026-11-27")
        _ = try GRDBLookRepository(database: db).createLook(.init(id: "wear", name: "持妆妆容", lookDate: date))
        await #expect(throws: WearReviewError.invalidMinutes) {
            try await media.installWearReview(.init(lookID: "wear", timepoint: .custom, customMinutes: -1),
                                              photo: (Data([1]), Data([2])))
        }
        try await media.installWearReview(.init(lookID: "wear", timepoint: .h4, makeupLoss: 2, oil: 0, notes: "测试"),
                                          photo: (Data([3]), Data([4])))
        let saved = try #require(try reviews.list(lookID: "wear").first)
        #expect(try reviews.list(lookID: "wear").count == 1)
        #expect(saved.minutes == 240)
        #expect(saved.oil == 0)
        #expect(saved.oxidation == nil)
        let id = try #require(saved.assetID)
        let file = try #require(try await media.assetURL(id: id))
        #expect(try Data(contentsOf: file) == Data([3]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count == 2)
    }

    @Test func lookPhotoBatchPreservesCoverAndDetails() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let directory = dir.appendingPathComponent("Media")
        let media = ProductMediaStore(database: db, directory: directory)
        let date = try PureDate(isoString: "2026-11-27")
        _ = try GRDBLookRepository(database: db).createLook(.init(id: "look", name: "妆容", lookDate: date))
        try await media.installLookPhotos(lookID: "look", photos: [(Data([1]), Data([2]))], main: true)
        try await media.installLookPhotos(lookID: "look", photos: [(Data([3]), Data([4])), (Data([5]), Data([6]))], main: false)
        let before = try await media.lookPhotos(lookID: "look")
        #expect(before.map(\.isMain) == [true, false, false])
        try db.write { try $0.execute(sql: "CREATE TRIGGER reject_look_photo BEFORE INSERT ON look_photos BEGIN SELECT RAISE(ABORT, 'test'); END") }
        await #expect(throws: (any Error).self) {
            try await media.installLookPhotos(lookID: "look", photos: [(Data([7]), Data([8]))], main: true)
        }
        #expect(try await media.lookPhotos(lookID: "look").map(\.id) == before.map(\.id))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 6)
        try db.write { try $0.execute(sql: "DROP TRIGGER reject_look_photo") }
        try await media.installLookPhotos(lookID: "look", photos: [(Data([9]), Data([0]))], main: true)
        let after = try await media.lookPhotos(lookID: "look")
        #expect(Array(after.dropFirst().map(\.id)) == Array(before.dropFirst().map(\.id)))
        #expect(!FileManager.default.fileExists(atPath: before[0].url.path))
        try await media.removeLookPhoto(lookID: "look", assetID: after[1].id)
        #expect(try await media.lookPhotos(lookID: "look").map(\.id) == [after[0].id, after[2].id])
        #expect(!FileManager.default.fileExists(atPath: after[1].url.path))
    }

    @Test func replacementRollbackAndSharedReference() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let root = dir.appendingPathComponent("Media")
        let media = ProductMediaStore(database: db, directory: root)
        let repo = GRDBProductRepository(database: db)
        for id in ["a", "b"] {
            _ = try repo.createProduct(.init(id: id, brandName: nil, categoryId: "cat-seed-l2_mk_blush", editedName: id, shade: nil))
        }
        try await media.installCover(productId: "a", original: Data([1]), thumbnail: Data([2]))
        let old = try #require(try await media.coverURL(productId: "a"))
        let stale = PendingMediaCleanupTask(assetId: "old-asset-id", relativePath: old.lastPathComponent, thumbnailPath: nil, enqueuedAt: "now")
        try db.write { try GRDBTrashRepository.saveCleanupQueue(in: $0, queue: [stale], nowISO: "now") }
        try await media.reconcile()
        #expect(try Data(contentsOf: old) == Data([2]))
        try db.write { db in
            try db.execute(sql: """
                INSERT INTO product_photos (id, product_id, asset_id, is_cover, created_at)
                SELECT 'shared', 'b', asset_id, 1, created_at FROM product_photos WHERE product_id='a';
                CREATE TRIGGER fail_cover BEFORE INSERT ON product_photos BEGIN SELECT RAISE(ABORT, 'failed'); END;
                """)
        }
        await #expect(throws: (any Error).self) {
            try await media.installCover(productId: "a", original: Data([3]), thumbnail: Data([4]))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 2)
        #expect(try await media.coverURL(productId: "a") == old)
        try db.write { try $0.execute(sql: "DROP TRIGGER fail_cover") }
        try await media.installCover(productId: "a", original: Data([3]), thumbnail: Data([4]))
        #expect(try Data(contentsOf: old) == Data([2]))
        let orphan = root.appendingPathComponent("bb-\(UUID().uuidString).jpg")
        try Data([0]).write(to: orphan)
        let reopened = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let fresh = ProductMediaStore(database: reopened, directory: root)
        try await fresh.reconcile()
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(try await fresh.coverURL(productId: "b") == old)
        let updated = try #require(try await fresh.coverURL(productId: "a"))
        #expect(try Data(contentsOf: updated) == Data([4]))
        try await fresh.installCover(productId: "b", original: Data([5]), thumbnail: Data([6]))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func retryAndRejectTraversal() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let root = dir.appendingPathComponent("Media")
        let media = ProductMediaStore(database: db, directory: root)
        let blocked = root.appendingPathComponent("blocked.jpg")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: dir)
        let tasks = [
            PendingMediaCleanupTask(assetId: "1", relativePath: "blocked.jpg", thumbnailPath: nil, enqueuedAt: "now"),
            PendingMediaCleanupTask(assetId: "2", relativePath: "../beautybox.sqlite", thumbnailPath: nil, enqueuedAt: "now"),
            PendingMediaCleanupTask(assetId: "3", relativePath: "alias/beautybox.sqlite", thumbnailPath: nil, enqueuedAt: "now")
        ]
        try db.write { try GRDBTrashRepository.saveCleanupQueue(in: $0, queue: tasks, nowISO: "now") }
        try await media.reconcile()
        let trash = GRDBTrashRepository(database: db)
        #expect(try trash.fetchPendingMediaCleanupTasks().map(\.retryCount) == [1, 1, 1])
        try FileManager.default.removeItem(at: blocked)
        try await media.reconcile()
        #expect(try trash.fetchPendingMediaCleanupTasks().map(\.assetId) == ["2", "3"])
        #expect(FileManager.default.fileExists(atPath: path))
    }

    #if canImport(ImageIO)
    @Test func importsSelectedImageAndGeneratesThumbnail() async throws {
        let (dir, path) = try TestSupport.makeTempSQLitePath()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        _ = try GRDBProductRepository(database: db).createProduct(.init(id: "p", categoryId: "cat-seed-l2_mk_blush"))
        let media = ProductMediaStore(database: db, directory: dir.appendingPathComponent("Media"))
        // 800 x 1 RGB PNG generated from zero-valued pixels.
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAyAAAAABCAIAAACpCl0xAAAAGUlEQVR4nO3BMQEAAADCoPVPbQlPoAAAuBoJYQABGwFq2wAAAABJRU5ErkJggg=="))
        try await media.replaceCover(productId: "p", imageData: png)
        let url = try #require(try await media.coverURL(productId: "p"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width <= 320)
        await #expect(throws: ProductMediaError.self) {
            try await media.replaceCover(productId: "p", imageData: Data([0]))
        }
        #expect(try await media.coverURL(productId: "p") == url)
    }
    #endif
}
