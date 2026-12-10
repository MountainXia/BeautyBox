import CoreGraphics
import StoreKitTest
import XCTest

final class InventoryJourneyTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
    }

    #if targetEnvironment(simulator)
    func testRecoveryOpensVerifiedCopiesOnlyAfterConfirmation() {
        app.terminate()
        app.launchEnvironment["BEAUTYBOX_RECOVERY_FIXTURE"] = UUID().uuidString
        app.launchEnvironment["BEAUTYBOX_RECOVERY_FIXTURE_MODE"] = "seed-and-damage"
        app.launch()

        let recovery = app.navigationBars["打开本机资料"]
        let original = app.buttons["recoveryOriginal"]
        let copy = app.buttons["recoveryCopy"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 25))
        XCTAssertTrue(original.exists)
        XCTAssertTrue(copy.exists)
        copy.tap()
        let confirm = app.alerts.buttons["确认打开"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertTrue(recovery.exists)
        XCTAssertFalse(app.tabBars.buttons["妆匣"].exists)

        copy.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        assertRecoveredProduct("Recovery Snapshot")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "BEAUTYBOX_RECOVERY_FIXTURE_MODE")
        app.launch()
        assertRecoveredProduct("Recovery Snapshot")

        app.terminate()
        app.launchEnvironment["BEAUTYBOX_RECOVERY_FIXTURE_MODE"] = "remove-index"
        app.launch()
        XCTAssertTrue(recovery.waitForExistence(timeout: 25))
        XCTAssertTrue(copy.exists)
        tapInventoryButton("recoveryOriginal")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        assertRecoveredProduct("Recovery Original")
    }

    private func assertRecoveredProduct(_ name: String) {
        let inventory = app.tabBars.buttons["妆匣"]
        XCTAssertTrue(inventory.waitForExistence(timeout: 20))
        inventory.tap()
        openProduct(name)
        assertCover()
    }
    #endif

    func testCreateEditImportCoverAndReadAfterRelaunch() {
        let original = "Test-Lipstick-" + String(UUID().uuidString.prefix(8))
        let shade = "Coral 08"
        let confirmedDate = "2031-06-05"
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
        app.buttons["editItem-1"].tap()
        let editShade = app.textFields["productShade"]
        editShade.tap()
        editShade.typeText(shade)
        let saveEdit = app.buttons["saveProduct"]
        saveEdit.tap()
        XCTAssertTrue(saveEdit.waitForNonExistence(timeout: 15), "编辑表单应在数据库保存完成后关闭")
        assertShade(shade)
        changeLifecycle("in_use", label: "记录开封", paoMonths: "12")
        assertLifecycle("使用中")
        changeLifecycle("finished", label: "标记为已用完", cancel: true)
        assertLifecycle("使用中")
        changeLifecycle("finished", label: "标记为已用完")
        assertLifecycle("已用完")
        confirmExpiry(confirmedDate)
        assertConfirmedExpiry(confirmedDate)
        openExpiryConfirmation()
        XCTAssertTrue(app.buttons["adoptExpiry"].waitForExistence(timeout: 10))
        capturePreview("expiry-confirmation")
        tapInventoryButton("cancelExpiryConfirmation")
        let pickerButton = app.buttons["pickCover"]
        for _ in 0..<3 where !pickerButton.isHittable { app.swipeDown() }
        pickerButton.tap()
        selectPhotoFromPicker()
        XCTAssertTrue(pickerButton.wait(for: \.isHittable, toEqual: true, timeout: 20), "选中图片后相册面板应关闭")
        assertCover()
        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        let rowWithCover = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND value == %@", original, "有封面")
        ).firstMatch
        XCTAssertTrue(rowWithCover.waitForExistence(timeout: 15), "妆匣应读回本地封面缩略图")
        openProduct(original)
        assertShade(shade)
        assertCover()
        assertLifecycle("已用完")
        assertConfirmedExpiry(confirmedDate)
    }

    func testCreateEditAndReadProductSpecificationAfterRelaunch() {
        let name = "Spec-" + String(UUID().uuidString.prefix(8))
        app.tabBars.buttons["妆匣"].tap()
        tapInventoryButton("newProduct")
        tapInventoryButton("chooseCategory")
        searchCategory(code: "L3_MK_LIP_STICK")
        tapInventoryButton("category-L3_MK_LIP_STICK")

        chooseSpecUnit("ml")
        let number = app.textFields["productSpecValue"]
        reachSpecControl(number)
        number.tap()
        number.typeText("30")
        let nameField = app.textFields["productName"]
        for _ in 0..<7 where !nameField.isHittable { app.swipeDown() }
        XCTAssertTrue(nameField.wait(for: \.isHittable, toEqual: true, timeout: 10))
        nameField.tap()
        nameField.typeText(name)
        tapInventoryButton("saveProduct")
        XCTAssertTrue(app.buttons["saveProduct"].waitForNonExistence(timeout: 15))

        openProduct(name)
        assertProductSpec("30ml")
        let edit = app.buttons["editItem-1"]
        reachSpecControl(edit)
        tapInventoryButton("editItem-1")
        chooseSpecUnit("其他")
        let custom = app.textFields["productSpecCustomUnit"]
        reachSpecControl(custom)
        custom.tap()
        custom.typeText("set")
        for _ in 0..<4 where !number.isHittable { app.swipeDown() }
        XCTAssertTrue(number.wait(for: \.isHittable, toEqual: true, timeout: 10))
        number.tap()
        XCTAssertEqual(number.value as? String, "30")
        number.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "2")
        tapInventoryButton("saveProduct")
        XCTAssertTrue(app.buttons["saveProduct"].waitForNonExistence(timeout: 15))
        assertProductSpec("2set")

        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        openProduct(name)
        assertProductSpec("2set")
    }

    private func chooseSpecUnit(_ unit: String) {
        let picker = app.descendants(matching: .any).matching(identifier: "productSpecUnit").firstMatch
        reachSpecControl(picker)
        picker.tap()
        let option = app.descendants(matching: .any).matching(identifier: "productSpecOption-" + unit).firstMatch
        XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 10))
        option.tap()
    }

    private func reachSpecControl(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<7 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10),
                      element.identifier, file: file, line: line)
    }

    private func assertProductSpec(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: "productDetailSpec").firstMatch
        let value = NSPredicate(format: "exists == true AND value == %@", expected)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: value, object: row)], timeout: 15)
        XCTAssertEqual(result, .completed, "规格应显示 \(expected)", file: file, line: line)
    }

    func testFilterInventoryAndManageIndependentLensBoxes() {
        let suffix = String(UUID().uuidString.prefix(8))
        let lipstick = "Filter-Lipstick-" + suffix
        let daily = "Filter-Daily-" + suffix
        let monthly = "Filter-Monthly-" + suffix
        app.tabBars.buttons["妆匣"].tap()
        createProduct(lipstick, category: "L3_MK_LIP_STICK")
        createProduct(daily, category: "L2_LN_COSMETIC", cycle: "日抛")
        createProduct(monthly, category: "L2_LN_COSMETIC", cycle: "月抛")

        let filter = app.buttons["inventoryCategoryFilter"]
        filter.tap()
        tapInventoryButton("browseCategory-L1_MAKEUP")
        tapInventoryButton("browseCategory-L2_MK_LIP")
        tapInventoryButton("filterCategory-L2_MK_LIP")
        XCTAssertTrue(inventoryProduct(lipstick).waitForExistence(timeout: 10))
        XCTAssertFalse(inventoryProduct(daily).exists)
        XCTAssertFalse(app.buttons["inventoryCycle-all"].exists)

        filter.tap()
        searchCategory(code: "L3_MK_LIP_STICK")
        tapInventoryButton("filterCategory-L3_MK_LIP_STICK")
        XCTAssertTrue(inventoryProduct(lipstick).waitForExistence(timeout: 10))
        XCTAssertTrue(filter.label.contains("口红/唇膏"))

        filter.tap()
        searchCategory(code: "L1_LENS")
        tapInventoryButton("filterCategory-L1_LENS")
        XCTAssertTrue(inventoryProduct(daily).waitForExistence(timeout: 10))
        XCTAssertTrue(inventoryProduct(monthly).exists)
        XCTAssertFalse(inventoryProduct(lipstick).exists)
        tapInventoryButton("inventoryCycle-daily")
        XCTAssertTrue(inventoryProduct(daily).exists)
        XCTAssertFalse(inventoryProduct(monthly).waitForExistence(timeout: 2))
        capturePreview("inventory-filter")
        tapInventoryButton("inventoryCycle-monthly")
        XCTAssertTrue(inventoryProduct(monthly).waitForExistence(timeout: 10))
        XCTAssertFalse(inventoryProduct(daily).exists)

        filter.tap()
        tapInventoryButton("filterCategory-all")
        XCTAssertTrue(inventoryProduct(daily).waitForExistence(timeout: 10))
        XCTAssertTrue(inventoryProduct(monthly).exists)
        XCTAssertTrue(inventoryProduct(lipstick).exists)
        XCTAssertFalse(app.buttons["inventoryCycle-all"].exists)

        openProduct(daily)
        editLensBox(1, eye: "左眼", power: "-2.50", batch: "L001")
        tapInventoryButton("addOwnedItem")
        editLensBox(2, eye: "右眼", power: "-3.25", batch: "R002")

        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        openProduct(daily)
        assertLensValue("lensPair-left", "-2.50")
        assertLensValue("lensPair-right", "-3.25")
        assertLensValue("lensBoxProfile-1", "左眼 · -2.50")
        assertLensValue("lensBoxBatch-1", "L001")
        assertLensValue("lensBoxProfile-2", "右眼 · -3.25")
        assertLensValue("lensBoxBatch-2", "R002")

        app.tabBars.buttons["妆容"].tap()
        tapInventoryButton("newLook")
        let lookName = "Test-Pair-" + suffix
        let name = app.textFields["lookName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText(lookName)
        tapInventoryButton("chooseLookItems")
        let pair = app.buttons["chooseLookLensPair"]
        for _ in 0..<3 where !pair.isHittable { app.swipeUp() }
        tapInventoryButton("chooseLookLensPair")
        tapInventoryButton("doneChoosingLookItems")
        let save = app.buttons["saveLook"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        openProduct(lookName)
        for power in ["-2.50 (左眼)", "-3.25 (右眼)"] {
            let snapshot = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", power)).firstMatch
            XCTAssertTrue(snapshot.waitForExistence(timeout: 10))
        }
    }

    private func editLensBox(_ box: Int, eye: String, power: String, batch: String) {
        let editID = "editLensBox-\(box)"
        let edit = app.buttons[editID]
        for _ in 0..<4 where !edit.isHittable { app.swipeUp() }
        tapInventoryButton(editID)
        let eyeSide = app.descendants(matching: .any).matching(identifier: "lensBoxEyeSide").firstMatch
        XCTAssertTrue(eyeSide.wait(for: \.isHittable, toEqual: true, timeout: 10))
        eyeSide.tap()
        let choice = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", eye)).firstMatch
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 10))
        choice.tap()
        let powerField = app.textFields["lensBoxPower"]
        XCTAssertTrue(powerField.waitForExistence(timeout: 10))
        powerField.tap()
        powerField.typeText(power)
        let batchField = app.textFields["lensBoxBatch"]
        batchField.tap()
        batchField.typeText(batch)
        let save = app.buttons["saveLensBox"]
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
    }

    private func assertLensValue(_ id: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<4 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssertEqual(row.value as? String, expected, file: file, line: line)
    }

    func testAddAndEditOneOfTwoItemsIndependently() {
        let name = "Test-Two-Items-" + String(UUID().uuidString.prefix(8))
        app.tabBars.buttons["妆匣"].tap()
        createProduct(name, category: "L3_MK_LIP_STICK", price: "21")
        openProduct(name)
        changeLifecycle("in_use", label: "记录开封")
        tapInventoryButton("addOwnedItem")
        let twoItems = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "productHeldCount", "2 支")
        ).firstMatch
        XCTAssertTrue(twoItems.waitForExistence(timeout: 15))
        assertLifecycle("未记录", item: 2)

        let editSecond = app.buttons["editItem-2"]
        for _ in 0..<4 where !editSecond.isHittable { app.swipeUp() }
        tapInventoryButton("editItem-2")
        typeItemPrice("37")
        let save = app.buttons["saveProduct"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))

        app.terminate()
        app.launch()
        app.tabBars.buttons["妆匣"].tap()
        openProduct(name)
        XCTAssertTrue(twoItems.waitForExistence(timeout: 15))
        assertLifecycle("使用中")
        assertItemPrice("21.00", item: 1)
        assertLifecycle("未记录", item: 2)
        assertItemPrice("37.00", item: 2)

        tapInventoryButton("addOwnedItem")
        assertHeldCount("3 支")
        tapInventoryButton("reduceOwnedItem")
        assertHeldCount("2 支")
        XCTAssertFalse(app.buttons["cancelItemReduction"].exists)
        tapInventoryButton("reduceOwnedItem")
        let sheet = app.buttons["cancelItemReduction"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["requestMoveToTrash"].exists)
        tapInventoryButton("reduceChoice-1")
        XCTAssertTrue(app.buttons["标记为已用完"].exists)
        tapInventoryButton("reduceChoice-2")
        tapInventoryButton("requestMoveToTrash")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["取消"].tap()
        XCTAssertTrue(sheet.exists)
        tapInventoryButton("requestMoveToTrash")
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["确认移入回收站"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15))
        assertHeldCount("1 支")
        assertLifecycle("使用中")
        assertItemPrice("21.00", item: 1)
    }

    private func assertHeldCount(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: "productHeldCount").firstMatch
        for _ in 0..<4 where !row.exists { app.swipeDown() }
        let expected = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "productHeldCount", value)
        ).firstMatch
        XCTAssertTrue(expected.waitForExistence(timeout: 15), file: file, line: line)
    }

    func testCreateEditAndReloadLookDiary() {
        let name = "Test-Look-" + String(UUID().uuidString.prefix(8))
        let product = "Test-Look-Product-" + String(UUID().uuidString.prefix(8))
        let notes = "This is a private test note."
        app.tabBars.buttons["妆匣"].tap()
        createProduct(product, category: "L3_MK_LIP_STICK")
        app.tabBars.buttons["妆容"].tap()
        tapInventoryButton("newLook")
        let nameField = app.textFields["lookName"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tap()
        nameField.typeText(name)
        tapInventoryButton("chooseLookItems")
        XCTAssertTrue(app.staticTexts[product].waitForExistence(timeout: 10))
        let item = app.buttons.matching(identifier: "lookItem-1").firstMatch
        XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 10))
        item.tap()
        tapInventoryButton("doneChoosingLookItems")
        let rating = app.buttons["lookRating-self-4"]
        for _ in 0..<5 where !rating.isHittable { app.swipeUp() }
        tapInventoryButton("lookRating-self-4")
        let save = app.buttons["saveLook"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))

        openProduct(name)
        XCTAssertEqual(app.staticTexts["lookTitle"].label, name)
        tapInventoryButton("pickLookMainPhoto")
        selectPhotoFromPicker()
        XCTAssertTrue(app.buttons["lookMainPhoto"].waitForExistence(timeout: 20))
        tapInventoryButton("editLook")
        let notesField = app.descendants(matching: .any).matching(identifier: "lookNotes").firstMatch
        for _ in 0..<5 where !notesField.isHittable { app.swipeUp() }
        XCTAssertTrue(notesField.wait(for: \.isHittable, toEqual: true, timeout: 10))
        notesField.tap()
        notesField.typeText(notes)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))

        app.terminate()
        app.launch()
        app.tabBars.buttons["妆容"].tap()
        openProduct(name)
        XCTAssertTrue(app.staticTexts["lookTitle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["lookMainPhoto"].waitForExistence(timeout: 15))
        let overall = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND value == %@", "整体满意度", "4 星")).firstMatch
        XCTAssertTrue(overall.exists)
        XCTAssertFalse(app.staticTexts["妆容协调度"].exists)
        let savedNotes = app.staticTexts["lookNotesDetail"]
        for _ in 0..<3 where !savedNotes.exists { app.swipeUp() }
        XCTAssertEqual(savedNotes.label, notes)
        let snapshot = app.staticTexts[product]
        if !snapshot.exists { app.swipeUp() }
        XCTAssertTrue(snapshot.waitForExistence(timeout: 10))
        let delete = app.buttons["deleteLook"]
        for _ in 0..<3 where !delete.isHittable { app.swipeUp() }
        tapInventoryButton("deleteLook")
        app.alerts.buttons["移入回收站"].tap()
        tapInventoryButton("recentlyDeletedLooks")
        tapInventoryButton("restoreLook")
        if app.navigationBars["最近删除"].exists {
            app.navigationBars["最近删除"].buttons.firstMatch.tap()
        }
        openProduct(name)
        XCTAssertTrue(app.buttons["lookMainPhoto"].waitForExistence(timeout: 15))
        tapInventoryButton("openLookShare")
        let generate = app.buttons["generateLookShare"]
        for _ in 0..<3 where !generate.isHittable { app.swipeUp() }
        tapInventoryButton("generateLookShare")
        let preview = app.images["lookSharePreview"]
        for _ in 0..<3 where !preview.exists { app.swipeUp() }
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        app.navigationBars["分享图片"].buttons.firstMatch.tap()
        tapInventoryButton("openWearTimeline")
        tapInventoryButton("addWearReview")
        let wearSave = app.buttons["saveWearReview"]
        wearSave.tap()
        XCTAssertTrue(wearSave.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["2 小时"].waitForExistence(timeout: 10))
    }

    func testDataToolsAvailableWithoutConfiguredMembership() {
        app.tabBars.buttons["我的"].tap()
        tapInventoryButton("openMembership")
        XCTAssertTrue(app.staticTexts["membershipUnconfigured"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["恢复购买"].exists)
        app.navigationBars["会员"].buttons.firstMatch.tap()
        tapInventoryButton("openDataTools")
        XCTAssertTrue(app.navigationBars["备份、恢复与导出"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["makeLocalBackup"].exists)
        XCTAssertTrue(app.buttons["importLocalBackup"].exists)
        XCTAssertFalse(app.buttons["makeCloudBackup"].exists)
        let cloudToggle = app.switches["enableCloudBackup"]
        let switchControl = cloudToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        let confirmation = app.staticTexts["cloudConsentDetails"]
        let enable = app.buttons["confirmCloudBackup"]
        let cancel = app.buttons["cancelCloudBackup"]
        XCTAssertTrue(cloudToggle.wait(for: \.isHittable, toEqual: true, timeout: 10))
        switchControl.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15), "iCloud 启用前必须显示备份内容和估算大小")
        XCTAssertTrue(confirmation.label.contains("私人备注"))
        for _ in 0..<3 where !cancel.isHittable { app.swipeUp() }
        tapInventoryButton("cancelCloudBackup")
        XCTAssertFalse(app.buttons["makeCloudBackup"].exists)
        for _ in 0..<3 where !cloudToggle.isHittable { app.swipeDown() }
        XCTAssertTrue(cloudToggle.isHittable)
        switchControl.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        for _ in 0..<3 where !enable.isHittable { app.swipeUp() }
        tapInventoryButton("confirmCloudBackup")
        XCTAssertTrue(app.buttons["makeCloudBackup"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["备份、恢复与导出"].exists)
        for _ in 0..<3 where !cloudToggle.isHittable { app.swipeDown() }
        XCTAssertTrue(cloudToggle.isHittable)
        switchControl.tap()
        XCTAssertTrue(app.buttons["makeCloudBackup"].waitForNonExistence(timeout: 10))
    }

    #if targetEnvironment(simulator)
    func testLocalStoreKitTransactionsKeepExistingDataAccessible() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "BeautyBoxLocalStore", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = false
        session.clearTransactions()
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let monthly = "app.beautybox.native.localtest.monthly"
        let lifetime = "app.beautybox.native.localtest.lifetime"
        app.terminate()
        app.launchEnvironment["BEAUTYBOX_LOCAL_STOREKIT_TEST"] = "1"
        app.launch()

        let name = "StoreKit-Reg-" + String(UUID().uuidString.prefix(6))
        app.tabBars.buttons["妆匣"].tap()
        createProduct(name, category: "L3_MK_LIP_STICK")

        func membership() {
            app.tabBars.buttons["我的"].tap()
            if !app.navigationBars["会员"].exists { tapInventoryButton("openMembership") }
        }

        func verifyEntitlement(_ label: String) {
            let status = app.staticTexts["membershipStatus"]
            XCTAssertTrue(status.wait(for: \.label, toEqual: label, timeout: 20))
        }

        membership()
        verifyEntitlement("免费版")
        let monthlyButton = app.buttons["purchase-" + monthly]
        XCTAssertTrue(monthlyButton.wait(for: \.isHittable, toEqual: true, timeout: 30),
                      "Local StoreKit fixture did not load. Store status: \(app.staticTexts["membershipActionStatus"].exists ? app.staticTexts["membershipActionStatus"].label : "none").")
        tapInventoryButton("purchase-" + monthly)
        let cancelButton = NSPredicate(format: "label IN %@ OR identifier IN %@",
                                       ["Cancel", "Close", "取消", "关闭"],
                                       ["Cancel", "Close", "closeButton", "cancelButton"])
        let sheetHosts = [app, XCUIApplication(bundleIdentifier: "com.apple.springboard"),
                          XCUIApplication(bundleIdentifier: "com.apple.StoreKitUIService")]
        let choices = sheetHosts.map { $0.buttons.matching(cancelButton).firstMatch }
        let cancel = try XCTUnwrap(choices.first { $0.wait(for: \.isHittable, toEqual: true, timeout: 6) },
                                  "The local StoreKit payment sheet has no accessible Cancel or Close button.")
        cancel.tap()
        let purchaseStatus = app.staticTexts["membershipActionStatus"]
        let cancelled = purchaseStatus.wait(for: \.label, toEqual: "已取消购买。", timeout: 20)
        XCTAssertTrue(cancelled, "Actual StoreKit purchase status: \(purchaseStatus.exists ? purchaseStatus.label : "none").")
        verifyEntitlement("免费版")
        print("BeautyBox StoreKit verified: cancellation")
        session.disableDialogs = true

        tapInventoryButton("purchase-" + monthly)
        verifyEntitlement("PRO")
        print("BeautyBox StoreKit verified: purchase")
        let subscription = try XCTUnwrap(session.allTransactions().filter { $0.productIdentifier == monthly }
            .max { $0.identifier < $1.identifier })
        try session.disableAutoRenewForTransaction(identifier: subscription.identifier)
        verifyEntitlement("PRO")
        print("BeautyBox StoreKit verified: auto-renew disabled with entitlement retained")
        try session.expireSubscription(productIdentifier: monthly)
        app.terminate()
        app.launch()
        membership()
        verifyEntitlement("免费版")
        print("BeautyBox StoreKit verified: expiration")

        tapInventoryButton("purchase-" + lifetime)
        verifyEntitlement("PRO")
        let purchase = try XCTUnwrap(session.allTransactions().last { $0.productIdentifier == lifetime })
        try session.refundTransaction(identifier: purchase.identifier)
        app.terminate()
        app.launch()
        membership()
        verifyEntitlement("免费版")
        print("BeautyBox StoreKit verified: refund")

        app.navigationBars["会员"].buttons.firstMatch.tap()
        tapInventoryButton("openDataTools")
        XCTAssertTrue(app.buttons["makeLocalBackup"].isEnabled)
        XCTAssertTrue(app.buttons["importLocalBackup"].isEnabled)
        let export = app.buttons["exportDataJSON"]
        for _ in 0..<3 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.isHittable && export.isEnabled)
        app.tabBars.buttons["妆匣"].tap()
        XCTAssertTrue(inventoryProduct(name).waitForExistence(timeout: 10))
    }
    #endif

    func testDailyRecordsAndUnifiedTrash() {
        let name = "Test-Daily-" + String(UUID().uuidString.prefix(8))
        app.tabBars.buttons["妆匣"].tap()
        createProduct(name, category: "L3_MK_LIP_STICK")
        app.tabBars.buttons["日常"].tap()
        tapInventoryButton("openUsageLog")
        tapInventoryButton("newUsageLog")
        tapInventoryButton("chooseUsageItem")
        let choice = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "usageItemOption", name)
        ).firstMatch
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 10), app.debugDescription)
        choice.tap()
        tapInventoryButton("saveUsageLog")
        let usage = app.staticTexts["usageProduct"]
        XCTAssertTrue(usage.waitForExistence(timeout: 15))
        XCTAssertEqual(usage.label, name)
        app.navigationBars["单品使用打卡"].buttons.firstMatch.tap()

        tapInventoryButton("openSkinDiary")
        tapInventoryButton("newSkinDiary")
        let diary = app.descendants(matching: .any).matching(identifier: "skinDiaryNotes").firstMatch
        XCTAssertTrue(diary.waitForExistence(timeout: 10))
        diary.tap()
        diary.typeText("Private skin note.")
        tapInventoryButton("saveSkinDiary")
        let savedNote = app.staticTexts["skinDiaryNote"]
        XCTAssertTrue(savedNote.waitForExistence(timeout: 15))
        XCTAssertEqual(savedNote.label, "Private skin note.")
        app.navigationBars["肌肤日记"].buttons.firstMatch.tap()

        tapInventoryButton("openRoutine")
        tapInventoryButton("newRoutine")
        let routine = app.textFields["routineName"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        routine.typeText("Evening test")
        let step = app.textFields["routineStepName"].firstMatch
        step.tap()
        step.typeText("Moisturize")
        tapInventoryButton("saveRoutine")
        tapInventoryButton("runRoutine")
        tapInventoryButton("saveRoutineExecution")
        let savedStep = app.descendants(matching: .any).matching(identifier: "routineExecutionStep").firstMatch
        XCTAssertTrue(savedStep.waitForExistence(timeout: 15))
        XCTAssertEqual(savedStep.label, "Moisturize")
        XCTAssertEqual(savedStep.value as? String, "已完成")

        app.tabBars.buttons["妆匣"].tap()
        openProduct(name)
        moveWholeProductToTrash()
        app.tabBars.buttons["我的"].tap()
        tapInventoryButton("openTrashCenter")
        let trashed = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "trashEntry", name)).firstMatch
        XCTAssertTrue(trashed.wait(for: \.isHittable, toEqual: true, timeout: 10))
        trashed.tap()
        tapInventoryButton("restoreTrashSelection")
        XCTAssertTrue(trashed.waitForNonExistence(timeout: 15))
        app.tabBars.buttons["妆匣"].tap()
        openProduct(name)
        XCTAssertTrue(app.buttons["addOwnedItem"].waitForExistence(timeout: 10))
    }

    private func moveWholeProductToTrash() {
        let remove = app.buttons["removeWholeProduct"]
        for _ in 0..<4 where !remove.isHittable { app.swipeUp() }
        tapInventoryButton("removeWholeProduct")
        let confirmation = app.alerts.buttons["移入回收站"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10))
        confirmation.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 15))
    }

    private func createProduct(_ name: String, category: String, cycle: String? = nil, price: String? = nil) {
        tapInventoryButton("newProduct")
        tapInventoryButton("chooseCategory")
        searchCategory(code: category)
        tapInventoryButton("category-" + category)
        if let cycle {
            let picker = app.descendants(matching: .any).matching(identifier: "productReplacementCycle").firstMatch
            XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 10))
            picker.tap()
            let option = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", cycle)).firstMatch
            XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 10))
            option.tap()
        }
        let field = app.textFields["productName"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(name)
        if let price { typeItemPrice(price) }
        let save = app.buttons["saveProduct"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        XCTAssertTrue(inventoryProduct(name).waitForExistence(timeout: 10))
    }

    private func typeItemPrice(_ price: String) {
        let field = app.textFields["itemPrice"]
        for _ in 0..<3 where !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        field.tap()
        field.typeText(price)
    }

    private func assertItemPrice(_ price: String, item: Int, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: "itemPurchasePrice-\(item)").firstMatch
        for _ in 0..<4 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssertTrue((row.value as? String)?.hasSuffix(price) == true, file: file, line: line)
    }

    private func searchCategory(code: String) {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(code)
    }

    private func tapInventoryButton(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id]
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), id, file: file, line: line)
        button.tap()
    }

    private func inventoryProduct(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func confirmExpiry(_ date: String) {
        openExpiryConfirmation()
        let field = app.textFields["expiryManualDate"]
        field.tap()
        field.typeText(date)
        let save = app.buttons["saveExpiryConfirmation"]
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
    }

    private func openExpiryConfirmation() {
        let action = app.buttons["expiryConfirm"]
        for _ in 0..<3 where !action.isHittable { app.swipeUp() }
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 10))
        action.tap()
        let field = app.textFields["expiryManualDate"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }

    private func capturePreview(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "BeautyBoxPreview-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertConfirmedExpiry(_ date: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(identifier: "confirmedExpiry").firstMatch
        for _ in 0..<3 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertEqual(row.value as? String, date, file: file, line: line)
    }

    private func changeLifecycle(_ state: String, label: String, cancel: Bool = false, paoMonths: String? = nil) {
        let menu = app.buttons["lifecycleMenu"]
        if !menu.isHittable { app.swipeDown() }
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 15))
        menu.tap()
        let action = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "lifecycle-" + state, label)
        ).firstMatch
        if !action.isHittable { app.swipeUp() }
        if !action.wait(for: \.isHittable, toEqual: true, timeout: 10) {
            let relevant = app.debugDescription.split(separator: "\n").filter {
                $0.contains("状态") || $0.contains("开封") || $0.contains("用完") || $0.contains("Menu")
            }.prefix(12).joined(separator: " | ")
            XCTFail("状态菜单动作不可点：\(label)。界面：\(relevant)")
            return
        }
        action.tap()
        if let paoMonths {
            let pao = app.textFields["lifecyclePAO"]
            XCTAssertTrue(pao.waitForExistence(timeout: 10))
            pao.tap()
            pao.typeText(paoMonths)
        }
        let button = app.buttons[cancel ? "cancelLifecycle" : "confirmLifecycle"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "未弹出「\(label)」确认页。当前导航：\(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 15))
    }

    private func assertLifecycle(_ expected: String, item: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        let status = app.descendants(matching: .any).matching(identifier: "lifecycleStatus-\(item)").firstMatch
        for _ in 0..<4 where !status.exists { app.swipeUp() }
        XCTAssertTrue(status.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssertEqual(status.value as? String, expected, file: file, line: line)
    }

    private func selectPhotoFromPicker(file: StaticString = #filePath, line: UInt = #line) {
        let navigationBar = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["照片", "Photos"])).firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 15), "应呈现系统照片面板", file: file, line: line)
        let deadline = Date().addingTimeInterval(25)
        let viewport = app.frame
        let toolbarEnd = (navigationBar.frame.maxY - viewport.minY) / viewport.height
        var lastScreenshot = XCUIScreen.main.screenshot()
        repeat {
            lastScreenshot = XCUIScreen.main.screenshot()
            if let image = lastScreenshot.image.cgImage,
               let point = fixtureCenter(in: image, below: toolbarEnd) {
                app.coordinate(withNormalizedOffset: point).tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        let attachment = XCTAttachment(screenshot: lastScreenshot)
        attachment.name = "System photo picker"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("系统选图面板已打开，但截图没有显示 CI 投放的洋红色合成照片。", file: file, line: line)
    }

    /// The CI-only solid magenta fixture remains recognizable even when Photos
    /// exposes its thumbnails as private accessibility elements.
    private func fixtureCenter(in image: CGImage, below toolbar: CGFloat) -> CGVector? {
        let width = 100
        let height = Int((Double(image.height) / Double(image.width) * Double(width)).rounded())
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let colors = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: colors,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }
        func matches(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return pixels[i] >= 220 && pixels[i + 1] <= 40 && (145...205).contains(pixels[i + 2])
        }
        // Require a filled neighborhood so text, icons and single pixels are excluded.
        var matchesInGrid: [CGPoint] = []
        for y in max(3, Int(toolbar * CGFloat(height)) + 3)..<Int(0.86 * Double(height)) {
            for x in 3..<(width - 3) {
                if (-3...3).allSatisfy({ dy in (-3...3).allSatisfy { dx in matches(x + dx, y + dy) } }) {
                    matchesInGrid.append(CGPoint(x: x, y: y))
                }
            }
        }
        guard matchesInGrid.count >= 16 else { return nil }
        let center = matchesInGrid[matchesInGrid.count / 2]
        return CGVector(dx: (center.x + 0.5) / CGFloat(width), dy: (center.y + 0.5) / CGFloat(height))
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
