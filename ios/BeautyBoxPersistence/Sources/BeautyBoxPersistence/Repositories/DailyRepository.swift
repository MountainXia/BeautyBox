import Foundation
import BeautyBoxCore
import GRDB

public struct UsageLogEntry: Identifiable, Sendable {
    public let id: String
    public let itemID: String
    public let itemLabel: String
    public let usedOn: PureDate
    public let wearCount: Int
    public let scene: String?
    public let feeling: String?
    public let notes: String?
}

public struct LensUsageTotals: Sendable {
    public let wearCount: Int
    public let daysSinceOpening: Int?
}

public struct UsageHistory: Sendable {
    public let entries: [UsageLogEntry]
    public let lensTotals: [String: LensUsageTotals]
}

public struct SkinDiaryInput: Sendable {
    public let date: PureDate
    public let tags: [String]
    public let notes: String?

    public init(date: PureDate, tags: [String] = [], notes: String? = nil) {
        self.date = date
        self.tags = tags
        self.notes = notes
    }
}

public struct SkinDiaryEntry: Identifiable, Sendable {
    public let id: String
    public let date: String
    public let tags: [String]
    public let notes: String?
    public let assetIDs: [String]
}

public enum DailyRecordError: Error, LocalizedError {
    case unavailableItem, invalidWearCount, invalidTimestamp, emptyRoutine, staleRoutine

    public var errorDescription: String? {
        switch self {
        case .unavailableItem: "所选实物已用完、归档或移入回收站，请重新选择。"
        case .invalidWearCount: "请输入正整数次数。"
        case .invalidTimestamp: "无法读取这次打卡的日期。"
        case .emptyRoutine: "请填写流程名称和至少一个步骤。"
        case .staleRoutine: "护肤流程已变动，请重新打开后打卡。"
        }
    }
}

public struct GRDBDailyRepository: Sendable {
    let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) { self.database = database }

    public func logUsage(itemID: String, on date: Date, count: Int = 1, scene: String? = nil,
                         feeling: String? = nil, notes: String? = nil) throws {
        guard count > 0 else { throw DailyRecordError.invalidWearCount }
        let timestamp = BeautyBoxMigrator.utcNowISO8601(date)
        let now = BeautyBoxMigrator.utcNowISO8601()
        try database.write { db in
            _ = try Self.availableItem(id: itemID, in: db)
            try db.execute(sql: """
                INSERT INTO product_usage_logs (id, product_item_id, used_at, wear_count_delta, scene,
                                                feeling, notes_private, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, arguments: [UUID().uuidString.lowercased(), itemID, timestamp, count,
                                 Self.clean(scene), Self.clean(feeling), Self.clean(notes), now, now])
            try db.execute(sql: """
                UPDATE product_items SET last_used_at = ?, updated_at = ?
                WHERE id = ? AND (last_used_at IS NULL OR last_used_at < ?);
                """, arguments: [timestamp, now, itemID, timestamp])
        }
    }

    public func usageHistory(timeZone: TimeZone = .current) throws -> UsageHistory {
        try database.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT u.*, p.name AS product_name, c.specialty_group_code, i.lens_eye_side, i.lens_power, i.opened_date
                FROM product_usage_logs u JOIN product_items i ON i.id = u.product_item_id
                JOIN products p ON p.id = i.product_id JOIN categories c ON c.id = p.category_id
                ORDER BY u.used_at DESC, u.rowid DESC;
                """)
            var entries: [UsageLogEntry] = []
            var wearCounts: [String: Int] = [:]
            var wearDays: [String: Set<PureDate>] = [:]
            let iso = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            for row in rows {
                let raw: String = row["used_at"]
                let day: PureDate
                if let instant = iso.date(from: raw) ?? fractional.date(from: raw) {
                    let local = calendar.dateComponents([.year, .month, .day], from: instant)
                    day = try PureDate(year: local.year ?? 0, month: local.month ?? 0, day: local.day ?? 0)
                } else {
                    guard let storedDate = try? PureDate(isoString: raw) else { throw DailyRecordError.invalidTimestamp }
                    day = storedDate
                }
                let itemID: String = row["product_item_id"]
                let count: Int = row["wear_count_delta"]
                let name: String = row["product_name"]
                let side: String? = row["lens_eye_side"]
                let power: String? = row["lens_power"]
                let eye = side.flatMap(LensEyeSide.init(rawValue:))?.displayName
                let label = [name, eye, power].compactMap { $0 }.joined(separator: " · ")
                entries.append(UsageLogEntry(id: row["id"], itemID: itemID, itemLabel: label, usedOn: day,
                                             wearCount: count, scene: row["scene"], feeling: row["feeling"], notes: row["notes_private"]))
                if (row["specialty_group_code"] as String?) == "lens" {
                    let added = wearCounts[itemID, default: 0].addingReportingOverflow(count)
                    wearCounts[itemID] = added.overflow ? Int.max : added.partialValue
                    if let opening = row["opened_date"] as String? {
                        let openedOn = try PureDate(isoString: opening)
                        if wearDays[itemID] == nil { wearDays[itemID] = [] }
                        if count > 0, day >= openedOn { wearDays[itemID, default: []].insert(day) }
                    }
                }
            }
            let totals = Dictionary(uniqueKeysWithValues: wearCounts.map { id, count in
                (id, LensUsageTotals(wearCount: count, daysSinceOpening: wearDays[id]?.count))
            })
            return UsageHistory(entries: entries, lensTotals: totals)
        }
    }

    public func skinDiary() throws -> [SkinDiaryEntry] {
        try database.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM skin_diaries ORDER BY diary_date DESC, created_at DESC, rowid DESC")
            return try rows.map { row in
                let id: String = row["id"]
                let tags: String? = row["mood_tags_json"]
                let decoded = tags.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
                let assets = try String.fetchAll(db, sql: """
                    SELECT asset_id FROM skin_diary_photos WHERE skin_diary_id = ? ORDER BY sort_order, rowid;
                    """, arguments: [id])
                return SkinDiaryEntry(id: id, date: row["diary_date"], tags: decoded, notes: row["notes_private"], assetIDs: assets)
            }
        }
    }

    static func insertDiary(_ input: SkinDiaryInput, assetIDs: [String], in db: Database, now: String) throws {
        let id = UUID().uuidString.lowercased()
        var seen = Set<String>()
        let tags = input.tags.compactMap { clean($0) }.filter { seen.insert($0).inserted }
        let tagsJSON = tags.isEmpty ? nil : String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
        try db.execute(sql: """
            INSERT INTO skin_diaries (id, diary_date, mood_tags_json, notes_private, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?);
            """, arguments: [id, input.date.isoString, tagsJSON, clean(input.notes), now, now])
        for (order, asset) in assetIDs.enumerated() {
            try db.execute(sql: """
                INSERT INTO skin_diary_photos (id, skin_diary_id, asset_id, sort_order, created_at)
                VALUES (?, ?, ?, ?, ?);
                """, arguments: [UUID().uuidString.lowercased(), id, asset, order, now])
        }
    }

    static func availableItem(id: String, in db: Database) throws -> (ProductItemRecord, ProductRecord) {
        guard let item = try ProductItemRecord.fetchOne(db, key: id),
              item.deletedAt == nil, item.archivedAt == nil, item.lifecycleStatus != LifecycleStatus.finished.rawValue,
              let product = try ProductRecord.fetchOne(db, key: item.productId),
              product.deletedAt == nil, product.archivedAt == nil else { throw DailyRecordError.unavailableItem }
        return (item, product)
    }

    static func clean(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
