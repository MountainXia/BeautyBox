import Foundation
import GRDB
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

public enum ProductMediaError: Error, LocalizedError {
    case invalidImage, unsafePath, inactiveProduct

    public var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取选中的图片。"
        case .unsafePath: "照片存储路径无效。"
        case .inactiveProduct: "产品已删除或不存在。"
        }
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
        try installCover(productId: productId, original: jpeg(maxDimension: 2560), thumbnail: jpeg(maxDimension: 320))
        #else
        throw ProductMediaError.invalidImage
        #endif
    }

    // Keep writes inside the database writer lock so startup reconciliation cannot race an import.
    func installCover(productId: String, original: Data, thumbnail: Data) throws {
        let id = UUID().uuidString
        let primary = "bb-\(id).jpg"
        let small = "bb-\(id)-thumb.jpg"
        let now = BeautyBoxMigrator.utcNowISO8601()
        let digest = SHA256Hasher.hexDigest(data: original)
        var created: [URL] = []
        do {
            try database.write { db in
                guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM products WHERE id = ? AND deleted_at IS NULL)", arguments: [productId]) == true
                else { throw ProductMediaError.inactiveProduct }
                try prepareDirectory()
                for (name, bytes) in [(primary, original), (small, thumbnail)] {
                    let url = try safeURL(name)
                    try bytes.write(to: url, options: .withoutOverwriting)
                    created.append(url)
                }
                let old = try String.fetchAll(db, sql: "SELECT asset_id FROM product_photos WHERE product_id = ? AND is_cover = 1", arguments: [productId])
                try MediaAssetRecord(id: id, relativePath: primary, thumbnailPath: small, mimeType: "image/jpeg",
                                     byteSize: Int64(original.count), sha256: digest, createdAt: now, updatedAt: now).insert(db)
                try db.execute(sql: "DELETE FROM product_photos WHERE product_id = ? AND is_cover = 1", arguments: [productId])
                try db.execute(sql: "INSERT INTO product_photos (id, product_id, asset_id, is_cover, created_at) VALUES (?, ?, ?, 1, ?)",
                               arguments: [UUID().uuidString, productId, id, now])
                _ = try GRDBTrashRepository.enqueueUnreferencedAssets(in: db, assetIds: Set(old), nowISO: now)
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
