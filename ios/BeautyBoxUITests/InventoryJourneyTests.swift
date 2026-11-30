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
        let saveEdit = app.buttons["saveProduct"]
        saveEdit.tap()
        XCTAssertTrue(saveEdit.waitForNonExistence(timeout: 15), "编辑表单应在数据库保存完成后关闭")
        assertShade(shade)
        app.buttons["pickCover"].tap()
        selectPhotoFromPicker()
        let pickerButton = app.buttons["pickCover"]
        XCTAssertTrue(pickerButton.wait(for: \.isHittable, toEqual: true, timeout: 20), "选中图片后相册面板应关闭")
        assertCover()
        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        openProduct(original)
        assertShade(shade)
        assertCover()
    }

    private func selectPhotoFromPicker(file: StaticString = #filePath, line: UInt = #line) {
        let navigationBar = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["照片", "Photos"])).firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 15), "应呈现系统照片面板", file: file, line: line)
        let assetLabel = NSPredicate(format: "label MATCHES[c] %@", "(Photo|照片|相片|图片|图像|Image)[,，:： 、].+")
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let asset = app.descendants(matching: .any).matching(assetLabel).allElementsBoundByIndex
                .first(where: { $0.isHittable && isThumbnail($0, below: navigationBar.frame.maxY) }) {
                asset.tap()
                return
            }
            if let thumbnail = (app.images.allElementsBoundByIndex + app.cells.allElementsBoundByIndex)
                .first(where: { $0.isHittable && isThumbnail($0, below: navigationBar.frame.maxY) }) {
                thumbnail.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "System photo picker"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = app.debugDescription.split(separator: "\n")
        let elements = hierarchy.suffix(40).joined(separator: " | ")
        XCTFail("找不到可点击的相册照片。选图元素：\(elements)", file: file, line: line)
    }

    private func isThumbnail(_ element: XCUIElement, below toolbar: CGFloat) -> Bool {
        let frame = element.frame
        return frame.minY >= toolbar && (48...180).contains(frame.width)
            && (48...180).contains(frame.height) && abs(frame.width - frame.height) <= 12
    }

    private func assertCover(file: StaticString = #filePath, line: UInt = #line) {
        let cover = app.descendants(matching: .any).matching(identifier: "productCover").firstMatch
        if !cover.waitForExistence(timeout: 25) {
            let error = app.staticTexts["productCoverError"]
            let explanation = error.exists ? error.label : "详情中未出现封面"
            XCTFail("封面验证失败：\(explanation)", file: file, line: line)
        }
    }

    private func assertShade(_ shade: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: "productDetailShade").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "详情应显示已保存的色号", file: file, line: line)
        XCTAssertEqual(row.value as? String, shade, file: file, line: line)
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
