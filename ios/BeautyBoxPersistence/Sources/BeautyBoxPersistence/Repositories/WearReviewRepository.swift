import Foundation
import GRDB

public enum WearTimepoint: String, CaseIterable, Codable, Hashable, Sendable {
    case fresh, h2, h4, h6, h8, custom

    public var minutes: Int? {
        switch self {
        case .fresh: 0
        case .h2: 120
        case .h4: 240
        case .h6: 360
        case .h8: 480
        case .custom: nil
        }
    }

    public var title: String {
        switch self {
        case .fresh: "刚完妆"
        case .custom: "自定义"
        default: "\((minutes ?? 0) / 60) 小时"
        }
    }
}

public struct WearReviewInput: Sendable {
    public var lookID: String
    public var capturedAt: Date
    public var timepoint: WearTimepoint
    public var customMinutes: Int?
    public var makeupLoss: Int?
    public var oxidation: Int?
    public var oil: Int?
    public var rating: Int?
    public var notes: String?

    public init(lookID: String, capturedAt: Date = Date(), timepoint: WearTimepoint, customMinutes: Int? = nil,
                makeupLoss: Int? = nil, oxidation: Int? = nil, oil: Int? = nil, rating: Int? = nil, notes: String? = nil) {
        self.lookID = lookID
        self.capturedAt = capturedAt
        self.timepoint = timepoint
        self.customMinutes = customMinutes
        self.makeupLoss = makeupLoss
        self.oxidation = oxidation
        self.oil = oil
        self.rating = rating
        self.notes = notes
    }
}

public struct WearReviewRecord: Identifiable, Codable, FetchableRecord, Sendable {
    public let id: String
    public let assetID: String?
    public let capturedAt: String
    public let minutes: Int
    public let timepoint: WearTimepoint
    public let makeupLoss: Int?
    public let oxidation: Int?
    public let oil: Int?
    public let rating: Int?
    public let notes: String?

    enum CodingKeys: String, CodingKey {
        case id, assetID = "asset_id", capturedAt = "captured_at", minutes = "wear_minutes", timepoint = "timepoint_key"
        case makeupLoss = "makeup_loss_level", oxidation = "oxidation_level", oil = "oil_level"
        case rating = "overall_rating", notes = "notes_private"
    }
}

public enum WearReviewError: Error, LocalizedError {
    case invalidMinutes, invalidLevel

    public var errorDescription: String? {
        switch self {
        case .invalidMinutes: "请输入非负整数分钟数。"
        case .invalidLevel: "持妆评分或程度超出可选范围。"
        }
    }
}

public struct GRDBWearReviewRepository: Sendable {
    let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) { self.database = database }

    public func list(lookID: String) throws -> [WearReviewRecord] {
        try database.read { db in
            try WearReviewRecord.fetchAll(db, sql: """
                SELECT w.* FROM wear_reviews w JOIN looks l ON l.id = w.look_id
                WHERE w.look_id = ? AND l.deleted_at IS NULL ORDER BY w.captured_at, w.rowid;
                """, arguments: [lookID])
        }
    }

    static func insert(_ input: WearReviewInput, assetID: String?, in db: Database, now: String) throws {
        guard let minutes = input.timepoint.minutes ?? input.customMinutes, minutes >= 0 else {
            throw WearReviewError.invalidMinutes
        }
        guard [input.makeupLoss, input.oxidation, input.oil].compactMap({ $0 }).allSatisfy({ (0...4).contains($0) }),
              input.rating.map({ (1...5).contains($0) }) ?? true else {
            throw WearReviewError.invalidLevel
        }
        guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM looks WHERE id = ? AND deleted_at IS NULL)",
                                arguments: [input.lookID]) == true else { throw ProductMediaError.inactiveLook }
        let notes = input.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        try db.execute(sql: """
            INSERT INTO wear_reviews
                (id, look_id, asset_id, captured_at, wear_minutes, timepoint_key, overall_rating,
                 makeup_loss_level, oxidation_level, oil_level, notes_private, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, arguments: [UUID().uuidString.lowercased(), input.lookID, assetID, BeautyBoxMigrator.utcNowISO8601(input.capturedAt),
                             minutes, input.timepoint.rawValue, input.rating, input.makeupLoss, input.oxidation, input.oil,
                             notes?.isEmpty == false ? notes : nil, now, now])
    }
}
