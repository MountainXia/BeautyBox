import Foundation
import GRDB
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

public enum ProductMediaError: Error, LocalizedError {
    case invalidImage, unsafePath, inactiveProduct, inactiveLook

    public var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取选中的图片。"
        case .unsafePath: "照片存储路径无效。"
        case .inactiveProduct: "产品已删除或不存在。"
        case .inactiveLook: "妆容已移入回收站或不存在。"
        }
    }
}

public struct LookPhoto: Sendable, Identifiable {
    public let id: String
    public let url: URL
    public let thumbnailURL: URL
    public let isMain: Bool
}

public struct PreparedPhoto: Sendable {
    fileprivate let original: Data
    fileprivate let thumbnail: Data

    fileprivate init(original: Data, thumbnail: Data) {
        self.original = original
        self.thumbnail = thumbnail
    }
}

public actor ProductMediaStore {
    private let database: BeautyBoxDatabase
    private let directory: URL
    private let files = FileManager.default

    public init(database: BeautyBoxDatabase, directory: URL) {
        self.database = database
        self.directory = directory.standardizedFileURL
    }

    public func replaceCover(productId: String, imageData: Data) throws {
        let image = try prepareImage(imageData)
        try installCover(productId: productId, original: image.original, thumbnail: image.thumbnail)
    }

    public func preparePhoto(_ imageData: Data) throws -> PreparedPhoto {
        let image = try prepareImage(imageData)
        return PreparedPhoto(original: image.original, thumbnail: image.thumbnail)
    }

    private func prepareImage(_ imageData: Data) throws -> (original: Data, thumbnail: Data) {
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw ProductMediaError.invalidImage
        }
        func jpeg(maxDimension: Int) throws -> Data {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
            ]
            let data = NSMutableData()
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let output = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw ProductMediaError.invalidImage }
            CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(output) else { throw ProductMediaError.invalidImage }
            return data as Data
        }
        return try (jpeg(maxDimension: 2560), jpeg(maxDimension: 320))
        #else
        throw ProductMediaError.invalidImage
        #endif
    }

    // Keep writes inside the database writer lock so startup reconciliation cannot race an import.
    func installCover(productId: String, original: Data, thumbnail: Data) throws {
        try writePhotoAssets([(original, thumbnail)]) { db, ids, now in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM products WHERE id = ? AND deleted_at IS NULL)", arguments: [productId]) == true
            else { throw ProductMediaError.inactiveProduct }
            let old = try String.fetchAll(db, sql: "SELECT asset_id FROM product_photos WHERE product_id = ? AND is_cover = 1", arguments: [productId])
            try db.execute(sql: "DELETE FROM product_photos WHERE product_id = ? AND is_cover = 1", arguments: [productId])
            try db.execute(sql: "INSERT INTO product_photos (id, product_id, asset_id, is_cover, created_at) VALUES (?, ?, ?, 1, ?)",
                           arguments: [UUID().uuidString, productId, ids[0], now])
            _ = try GRDBTrashRepository.enqueueUnreferencedAssets(in: db, assetIds: Set(old), nowISO: now)
        }
    }

    public func addLookPhotos(lookID: String, imageData: [Data], main: Bool) throws {
        try installLookPhotos(lookID: lookID, photos: imageData.map(prepareImage), main: main)
    }

    public func addLookPhotos(lookID: String, preparedPhotos: [PreparedPhoto], main: Bool) throws {
        try installLookPhotos(lookID: lookID, photos: preparedPhotos.map { ($0.original, $0.thumbnail) }, main: main)
    }

    public func addWearReview(_ input: WearReviewInput, imageData: Data?) throws {
        try installWearReview(input, photo: imageData.map(prepareImage))
    }

    func installWearReview(_ input: WearReviewInput, photo: (original: Data, thumbnail: Data)?) throws {
        if let photo {
            try writePhotoAssets([photo]) { db, ids, now in
                try GRDBWearReviewRepository.insert(input, assetID: ids[0], in: db, now: now)
            }
        } else {
            try database.write {
                try GRDBWearReviewRepository.insert(input, assetID: nil, in: $0, now: BeautyBoxMigrator.utcNowISO8601())
            }
        }
    }

    public func assetURL(id: String, thumbnail: Bool = false) throws -> URL? {
        try database.read { db in
            guard let asset = try MediaAssetRecord.fetchOne(db, key: id) else { return nil }
            return try safeURL(thumbnail ? asset.thumbnailPath ?? asset.relativePath : asset.relativePath)
        }
    }

    public func addSkinDiary(_ input: SkinDiaryInput, imageData: [Data]) throws {
        try installSkinDiary(input, photos: imageData.map(prepareImage))
    }

    public func addSkinDiary(_ input: SkinDiaryInput, preparedPhotos: [PreparedPhoto]) throws {
        try installSkinDiary(input, photos: preparedPhotos.map { ($0.original, $0.thumbnail) })
    }

    func installSkinDiary(_ input: SkinDiaryInput, photos: [(original: Data, thumbnail: Data)]) throws {
        if photos.isEmpty {
            try database.write {
                try GRDBDailyRepository.insertDiary(input, assetIDs: [], in: $0, now: BeautyBoxMigrator.utcNowISO8601())
            }
        } else {
            try writePhotoAssets(photos) { db, ids, now in
                try GRDBDailyRepository.insertDiary(input, assetIDs: ids, in: db, now: now)
            }
        }
    }

    func installLookPhotos(lookID: String, photos: [(original: Data, thumbnail: Data)], main: Bool) throws {
        guard !photos.isEmpty else { return }
        guard !main || photos.count == 1 else { throw ProductMediaError.invalidImage }
        try writePhotoAssets(photos) { db, ids, now in
            guard let look = try LookRecord.fetchOne(db, key: lookID), look.deletedAt == nil else {
                throw ProductMediaError.inactiveLook
            }
            if main {
                var old = Set(try String.fetchAll(db, sql: "SELECT asset_id FROM look_photos WHERE look_id = ? AND photo_role = 'main'", arguments: [lookID]))
                if let cover = look.coverAssetId { old.insert(cover) }
                try db.execute(sql: "DELETE FROM look_photos WHERE look_id = ? AND photo_role = 'main'", arguments: [lookID])
                try db.execute(sql: "UPDATE looks SET cover_asset_id = ?, updated_at = ? WHERE id = ?", arguments: [ids[0], now, lookID])
                try db.execute(sql: "INSERT INTO look_photos (id, look_id, asset_id, photo_role, created_at) VALUES (?, ?, ?, 'main', ?)",
                               arguments: [UUID().uuidString, lookID, ids[0], now])
                _ = try GRDBTrashRepository.enqueueUnreferencedAssets(in: db, assetIds: old, nowISO: now)
            } else {
                let last = try Int.fetchOne(db, sql: "SELECT MAX(sort_order) FROM look_photos WHERE look_id = ?", arguments: [lookID]) ?? -1
                for (offset, id) in ids.enumerated() {
                    let order = last.addingReportingOverflow(offset + 1)
                    try db.execute(sql: "INSERT INTO look_photos (id, look_id, asset_id, sort_order, created_at) VALUES (?, ?, ?, ?, ?)",
                                   arguments: [UUID().uuidString, lookID, id, order.overflow ? Int.max : order.partialValue, now])
                }
            }
        }
    }

    public func lookPhotos(lookID: String) throws -> [LookPhoto] {
        try database.read { db in
            guard let look = try LookRecord.fetchOne(db, key: lookID), look.deletedAt == nil else {
                throw ProductMediaError.inactiveLook
            }
            let rows = try Row.fetchAll(db, sql: "SELECT asset_id, photo_role FROM look_photos WHERE look_id = ? ORDER BY sort_order, rowid",
                                        arguments: [lookID])
            var links: [(id: String, main: Bool)] = []
            if let cover = look.coverAssetId { links.append((cover, true)) }
            links += rows.compactMap { row in
                let id: String = row["asset_id"]
                guard id != look.coverAssetId else { return nil }
                return (id, row["photo_role"] as String == "main")
            }
            return try links.compactMap { link in
                guard let asset = try MediaAssetRecord.fetchOne(db, key: link.id) else { return nil }
                return LookPhoto(id: asset.id, url: try safeURL(asset.relativePath),
                                 thumbnailURL: try safeURL(asset.thumbnailPath ?? asset.relativePath), isMain: link.main)
            }
        }
    }

    public func removeLookPhoto(lookID: String, assetID: String) throws {
        try database.write { db in
            guard let look = try LookRecord.fetchOne(db, key: lookID), look.deletedAt == nil else {
                throw ProductMediaError.inactiveLook
            }
            try db.execute(sql: "DELETE FROM look_photos WHERE look_id = ? AND asset_id = ?;", arguments: [lookID, assetID])
            guard db.changesCount > 0 || look.coverAssetId == assetID else { return }
            let now = BeautyBoxMigrator.utcNowISO8601()
            try db.execute(sql: """
                UPDATE looks SET cover_asset_id = CASE WHEN cover_asset_id = ? THEN NULL ELSE cover_asset_id END,
                    updated_at = ? WHERE id = ?;
                """, arguments: [assetID, now, lookID])
            _ = try GRDBTrashRepository.enqueueUnreferencedAssets(in: db, assetIds: [assetID], nowISO: now)
        }
        try? reconcile()
    }

    private func writePhotoAssets(
        _ photos: [(original: Data, thumbnail: Data)],
        _ link: (Database, [String], String) throws -> Void
    ) throws {
        let now = BeautyBoxMigrator.utcNowISO8601()
        var created: [URL] = []
        do {
            try database.write { db in
                try prepareDirectory()
                let ids = try photos.map { photo in
                    let id = UUID().uuidString
                    let primary = "bb-\(id).jpg"
                    let small = "bb-\(id)-thumb.jpg"
                    for (name, bytes) in [(primary, photo.original), (small, photo.thumbnail)] {
                        let url = try safeURL(name)
                        try bytes.write(to: url, options: .withoutOverwriting)
                        created.append(url)
                    }
                    try MediaAssetRecord(id: id, relativePath: primary, thumbnailPath: small, mimeType: "image/jpeg",
                                         byteSize: Int64(photo.original.count), sha256: SHA256Hasher.hexDigest(data: photo.original),
                                         createdAt: now, updatedAt: now).insert(db)
                    return id
                }
                try link(db, ids, now)
            }
        } catch {
            for url in created { try? files.removeItem(at: url) }
            throw error
        }
        // Failed cleanup stays queued. The newly committed cover is already available.
        try? reconcile()
    }

    public func coverURL(productId: String, thumbnail: Bool = true) throws -> URL? {
        try database.read { db in
            let asset = try MediaAssetRecord.fetchOne(db, sql: """
                SELECT a.* FROM media_assets a JOIN product_photos p ON p.asset_id = a.id
                WHERE p.product_id = ? AND p.is_cover = 1
                """, arguments: [productId])
            guard let asset else { return nil }
            return try safeURL(thumbnail ? asset.thumbnailPath ?? asset.relativePath : asset.relativePath)
        }
    }

    private func prepareDirectory() throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw ProductMediaError.unsafePath }
    }

    private func safeURL(_ path: String) throws -> URL {
        let components = path.components(separatedBy: "/")
        guard components.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }) else { throw ProductMediaError.unsafePath }
        var url = directory
        // Check each component, including dangling symlinks that resolve to a missing file.
        for component in [""] + components {
            if !component.isEmpty { url.appendPathComponent(component) }
            do {
                let attributes = try files.attributesOfItem(atPath: url.path)
                if attributes[.type] as? FileAttributeType == .typeSymbolicLink { throw ProductMediaError.unsafePath }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // New import destinations and already-cleaned queue entries may be absent.
            }
        }
        return url
    }

    public func reconcile() throws {
        try prepareDirectory()
        try database.write { db in
            let live = try String.fetchAll(db, sql: "SELECT relative_path FROM media_assets UNION SELECT thumbnail_path FROM media_assets WHERE thumbnail_path IS NOT NULL")
            // Protect aliases on case-insensitive Apple volumes as well as both path columns.
            let protected = Set(try live.map { try safeURL($0).path.precomposedStringWithCanonicalMapping.lowercased() })
            func removeIfUnused(_ path: String) throws {
                let url = try safeURL(path)
                if protected.contains(url.path.precomposedStringWithCanonicalMapping.lowercased()) { return }
                let attributes: [FileAttributeKey: Any]
                do { attributes = try files.attributesOfItem(atPath: url.path) }
                catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
                guard attributes[.type] as? FileAttributeType == .typeRegular else { throw ProductMediaError.unsafePath }
                try files.removeItem(at: url)
            }

            let queue = try GRDBTrashRepository.loadCleanupQueue(in: db)
            var pending: [PendingMediaCleanupTask] = []
            for task in queue {
                do {
                    try removeIfUnused(task.relativePath)
                    if let path = task.thumbnailPath { try removeIfUnused(path) }
                } catch {
                    pending.append(PendingMediaCleanupTask(assetId: task.assetId, relativePath: task.relativePath,
                        thumbnailPath: task.thumbnailPath, status: "failed", retryCount: task.retryCount == Int.max ? Int.max : task.retryCount + 1,
                        lastError: "cleanup_failed", enqueuedAt: task.enqueuedAt))
                }
            }
            if !queue.isEmpty {
                try GRDBTrashRepository.saveCleanupQueue(in: db, queue: pending, nowISO: BeautyBoxMigrator.utcNowISO8601())
            }
            // Sweep only files named by this writer, never arbitrary private files.
            let waiting = Set(pending.flatMap { [$0.relativePath, $0.thumbnailPath].compactMap { $0 } })
            for name in try files.contentsOfDirectory(atPath: directory.path) where !waiting.contains(name) {
                guard name.hasPrefix("bb-"), name.hasSuffix(".jpg") else { continue }
                var stem = String(name.dropFirst(3).dropLast(4))
                if stem.hasSuffix("-thumb") { stem.removeLast(6) }
                if UUID(uuidString: stem) != nil { try removeIfUnused(name) }
            }
        }
    }
}
