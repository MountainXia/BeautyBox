import Foundation
import Testing
import BeautyBoxPersistence

@Test("新装默认人民币，切换主币种在重开后保留")
func displayCurrencySurvivesReopen() throws {
    let (directory, path) = try TestSupport.makeTempSQLitePath()
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
        let db = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
        let repository = DisplayCurrencyRepository(database: db)
        #expect(try repository.load() == .cny)
        try repository.save(.jpy)
    }
    let reopened = try BeautyBoxDatabase.openV1(atPath: path, databaseDirectory: TestSupport.databaseDirectoryURL)
    #expect(try DisplayCurrencyRepository(database: reopened).load() == .jpy)
}
