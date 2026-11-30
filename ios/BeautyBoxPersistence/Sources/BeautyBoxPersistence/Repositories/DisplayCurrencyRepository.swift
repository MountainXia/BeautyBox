import Foundation
import GRDB
import BeautyBoxCore

public struct DisplayCurrencyRepository: Sendable {
    private let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) {
        self.database = database
    }

    public func load() throws -> CurrencyCode {
        try database.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value_json FROM app_settings WHERE key = 'primary_display_currency'") else {
                throw PersistenceError.recordNotFound(entity: "app_settings", id: "primary_display_currency")
            }
            return try JSONDecoder().decode(CurrencyCode.self, from: Data(json.utf8))
        }
    }

    public func save(_ currency: CurrencyCode) throws {
        let json = String(decoding: try JSONEncoder().encode(currency), as: UTF8.self)
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO app_settings(key, value_json, updated_at) VALUES ('primary_display_currency', ?, ?)
                ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at
                """, arguments: [json, BeautyBoxMigrator.utcNowISO8601()])
        }
    }
}
