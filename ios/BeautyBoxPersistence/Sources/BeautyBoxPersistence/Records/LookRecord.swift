import Foundation
import GRDB

/// 妆容记录 4 项选填评分（M7：严格允许任意 0~4 项留空存真 `NULL`，有效值仅限 1...5 整数）。
public struct LookRatings: Equatable, Hashable, Codable, Sendable {
    public let selfRating: Int?
    public let coordinationRating: Int?
    public let colorRating: Int?
    public let wearRating: Int?

    public init(
        selfRating: Int? = nil,
        coordinationRating: Int? = nil,
        colorRating: Int? = nil,
        wearRating: Int? = nil
    ) throws {
        try Self.validate("self_rating", selfRating)
        try Self.validate("coordination_rating", coordinationRating)
        try Self.validate("color_rating", colorRating)
        try Self.validate("wear_rating", wearRating)
        self.selfRating = selfRating
        self.coordinationRating = coordinationRating
        self.colorRating = colorRating
        self.wearRating = wearRating
    }

    private static func validate(_ field: String, _ value: Int?) throws {
        if let v = value, !(1...5).contains(v) {
            throw PersistenceError.invalidLookRating(field: field, value: v)
        }
    }
}

/// GRDB 记录映射：`looks` 表（妆容日记主记录）。
public struct LookRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "looks"

    public let id: String
    public var name: String
    public var lookDate: String
    public var style: String?
    public var scene: String?
    public var startedAt: String?
    public var finishedAt: String?
    public var durationMinutes: Int?
    public var durationSource: String
    public var coverAssetId: String?
    public var selfRating: Int?
    public var coordinationRating: Int?
    public var colorRating: Int?
    public var wearRating: Int?
    public var tagsJson: String?
    public var notesPrivate: String?
    public var archivedAt: String?
    public var deletedAt: String?
    public var trashExpiresAt: String?
    public var trashScope: String?
    public var deleteBatchId: String?
    public let createdAt: String
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case lookDate = "look_date"
        case style
        case scene
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case durationMinutes = "duration_minutes"
        case durationSource = "duration_source"
        case coverAssetId = "cover_asset_id"
        case selfRating = "self_rating"
        case coordinationRating = "coordination_rating"
        case colorRating = "color_rating"
        case wearRating = "wear_rating"
        case tagsJson = "tags_json"
        case notesPrivate = "notes_private"
        case archivedAt = "archived_at"
        case deletedAt = "deleted_at"
        case trashExpiresAt = "trash_expires_at"
        case trashScope = "trash_scope"
        case deleteBatchId = "delete_batch_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// GRDB 记录映射：`look_product_items` 表（单品关联 + 不可变历史快照）。
public struct LookProductItemRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "look_product_items"

    public let id: String
    public let lookId: String
    public var productItemId: String?
    public var stepKey: String?
    public var stepOrder: Int
    public let productNameSnapshot: String
    public let brandNameSnapshot: String?
    public let shadeSnapshot: String?
    public let categorySnapshot: String?
    public let specSnapshot: String?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case lookId = "look_id"
        case productItemId = "product_item_id"
        case stepKey = "step_key"
        case stepOrder = "step_order"
        case productNameSnapshot = "product_name_snapshot"
        case brandNameSnapshot = "brand_name_snapshot"
        case shadeSnapshot = "shade_snapshot"
        case categorySnapshot = "category_snapshot"
        case specSnapshot = "spec_snapshot"
        case createdAt = "created_at"
    }
}

/// 妆容日记聚合结果，含解析后的自由标签与关联快照列表。
public struct LookAggregate: Equatable, Sendable {
    public let look: LookRecord
    public let linkedItems: [LookProductItemRecord]
    public let tags: [String]
}
