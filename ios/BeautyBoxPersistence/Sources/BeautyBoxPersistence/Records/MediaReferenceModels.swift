import Foundation
import GRDB

/// GRDB 记录映射：`media_assets` 表（沙盒图片元数据及跨表引用归零清理锚点）。
public struct MediaAssetRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "media_assets"

    public let id: String
    public let relativePath: String
    public let thumbnailPath: String?
    public let mediaType: String
    public let mimeType: String
    public let byteSize: Int64
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let sha256: String
    public let createdAt: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case relativePath = "relative_path"
        case thumbnailPath = "thumbnail_path"
        case mediaType = "media_type"
        case mimeType = "mime_type"
        case byteSize = "byte_size"
        case pixelWidth = "pixel_width"
        case pixelHeight = "pixel_height"
        case sha256
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        relativePath: String,
        thumbnailPath: String? = nil,
        mediaType: String = "image",
        mimeType: String,
        byteSize: Int64,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        sha256: String,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.relativePath = relativePath
        self.thumbnailPath = thumbnailPath
        self.mediaType = mediaType
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sha256 = sha256
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 待物理删图清理队列任务（与 `beautybox_db.py` `app_settings['pending_media_cleanup_queue']` JSON 结构完全兼容）。
public struct PendingMediaCleanupTask: Codable, Equatable, Sendable {
    public let assetId: String
    public let relativePath: String
    public let thumbnailPath: String?
    public let status: String
    public let retryCount: Int
    public let lastError: String?
    public let enqueuedAt: String

    enum CodingKeys: String, CodingKey {
        case assetId = "asset_id"
        case relativePath = "relative_path"
        case thumbnailPath = "thumbnail_path"
        case status
        case retryCount = "retry_count"
        case lastError = "last_error"
        case enqueuedAt = "enqueued_at"
    }

    public init(
        assetId: String,
        relativePath: String,
        thumbnailPath: String?,
        status: String = "pending",
        retryCount: Int = 0,
        lastError: String? = nil,
        enqueuedAt: String
    ) {
        self.assetId = assetId
        self.relativePath = relativePath
        self.thumbnailPath = thumbnailPath
        self.status = status
        self.retryCount = retryCount
        self.lastError = lastError
        self.enqueuedAt = enqueuedAt
    }
}
