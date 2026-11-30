import XCTest

final class InventoryJourneyTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
    }

    func testCreateEditImportCoverAndReadAfterRelaunch() {
        let original = "Test-Lipstick-" + String(UUID().uuidString.prefix(8))
        let shade = "Coral 08"
        app.tabBars.buttons["妆匣"].tap()
        app.buttons["newProduct"].tap()
        app.buttons["chooseCategory"].tap()
        let category = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "category-")).firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()
        let name = app.textFields["productName"]
        name.tap()
        name.typeText(original)
        app.buttons["saveProduct"].tap()

        openProduct(original)
        app.buttons["editItem"].tap()
        let editShade = app.textFields["productShade"]
        editShade.tap()
        editShade.typeText(shade)
        app.buttons["saveProduct"].tap()
        XCTAssertTrue(app.staticTexts[shade].waitForExistence(timeout: 10))
        app.buttons["pickCover"].tap()
        // CI seeds the simulator camera roll before running the suite.
        let photo = app.scrollViews.images.firstMatch
        let cell = app.collectionViews.cells.firstMatch
        if cell.waitForExistence(timeout: 8) { cell.tap() }
        else {
            XCTAssertTrue(photo.waitForExistence(timeout: 8), "请先用 simctl addmedia 向模拟器导入测试照片")
            photo.tap()
        }
        XCTAssertTrue(app.images["productCover"].waitForExistence(timeout: 20))
        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        openProduct(original)
        XCTAssertTrue(app.staticTexts[shade].waitForExistence(timeout: 10))
        XCTAssertTrue(app.images["productCover"].waitForExistence(timeout: 10))
    }

    private func openProduct(_ name: String) {
        let product = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        if row.waitForExistence(timeout: 5) { row.tap() }
        else {
            XCTAssertTrue(product.waitForExistence(timeout: 5))
            product.tap()
        }
    }
}
