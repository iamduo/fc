import XCTest

@MainActor final class PadGestures: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments.append("-Testing")
    }

    func capture(_ title: String) {
        let frame = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        frame.name = title
        frame.lifetime = .keepAlways
        add(frame)
    }

    func testEmptyRoll() {
        app.launchArguments.append("-EmptyRoll")
        app.launch()
        XCTAssertTrue(app.buttons["Files"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Photos"].exists)
        capture("Import")
    }

    func testIndependentDetail() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try XCTSkipIf(app.buttons["Files"].exists, "Pass example originals to prepare.sh for gesture tests")
        let photo = app.descendants(matching: .any)["photo"]
        let detail = app.descendants(matching: .any)["detail"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        if !detail.exists { app.buttons["Detail"].tap() }
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        app.buttons["detail-16"].tap()
        XCTAssertEqual(detail.value as? String, "16.00")
        app.buttons["detail-3"].tap()
        detail.doubleTap()
        XCTAssertEqual(detail.value as? String, "6.00")
        detail.pinch(withScale: 1.8, velocity: 1.2)
        XCTAssertGreaterThan(Double(detail.value as? String ?? "") ?? 0, 6)
        let initial = app.buttons["proof-2"].screenshot().pngRepresentation
        let left = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let right = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.1, thenDragTo: right)
        XCTAssertNotEqual(initial, app.buttons["proof-2"].screenshot().pngRepresentation)
        photo.doubleTap()
        XCTAssertEqual(photo.value as? String, "2.00")
        XCTAssertTrue(detail.exists)
        app.buttons["detail-8"].tap()
        XCTAssertEqual(detail.value as? String, "8.00")
        capture("Split")
        photo.pinch(withScale: 2.6, velocity: 2)
        photo.pinch(withScale: 2.6, velocity: 2)
        XCTAssertGreaterThan(Double(photo.value as? String ?? "") ?? 0, 6)
        app.buttons["Hide detail"].tap()
        app.buttons["Detail"].tap()
        XCTAssertEqual(detail.value as? String, "8.00")
        app.buttons["Fit"].tap()
        XCTAssertEqual(photo.value as? String, "1.00")
    }

    func testFullRange() throws {
        app.launch()
        try XCTSkipIf(app.buttons["Files"].exists, "Pass example originals to prepare.sh for gesture tests")
        let far = app.buttons["proof-4"]
        XCTAssertTrue(far.waitForExistence(timeout: 6))
        for (axis, limit) in [("film_ev","3.00"), ("print_ev","2.00"), ("warmth","0.60"), ("tint","0.45")] {
            if !app.buttons[axis].isSelected { app.buttons[axis].tap() }
            XCTAssertTrue(app.buttons["Full range"].isSelected)
            XCTAssertTrue(far.label.contains("+" + limit))
            XCTAssertTrue(app.buttons["proof-0"].label.contains("-" + limit))
            far.tap()
            XCTAssertTrue(app.buttons[axis].label.contains("+" + limit))
            XCTAssertTrue(far.isSelected)
            if axis == "warmth" {
                capture("Warmth")
                app.buttons["Fine range"].tap()
                XCTAssertTrue(app.buttons["proof-0"].label.contains("+0.20"))
                XCTAssertTrue(far.isSelected)
            }
            app.buttons["Undo"].tap()
            XCTAssertTrue(app.buttons[axis].label.contains("0.00"))
        }
        app.buttons["warmth"].tap()
        XCTAssertTrue(app.buttons["Fine range"].isSelected)
        app.buttons["Full range"].tap()
        XCTAssertTrue(far.label.contains("+0.60"))
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
    }

    func testInspect() throws {
        app.launch()
        try XCTSkipIf(app.buttons["Files"].exists, "Pass example originals to prepare.sh for gesture tests")
        let photo = app.descendants(matching: .any)["photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        let frame = app.buttons["Actual proof pixels"]
        if frame.exists {
            frame.tap()
            app.buttons["Fit"].tap()
        }
        photo.doubleTap()
        XCTAssertEqual(photo.value as? String, "2.00")
        photo.doubleTap()
        XCTAssertEqual(photo.value as? String, "1.00")
        photo.pinch(withScale: 1.8, velocity: 1.0)
        XCTAssertNotEqual(photo.value as? String, "1.00")
        app.buttons["Fit"].tap()
        app.buttons["film_ev"].tap()
        app.buttons["Add one hundredth"].tap()
        capture("Precision")
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.buttons["film_ev"].label.contains("0.01"))
        app.buttons["Film finish"].tap()
        XCTAssertTrue(app.staticTexts["Diffusion"].waitForExistence(timeout: 3))
        let grain = app.descendants(matching: .any)["finish-Grain"]
        let low = grain.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let high = grain.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        low.press(forDuration: 0.1, thenDragTo: high)
        XCTAssertNotEqual(grain.value as? String, "0.70")
        XCTAssertTrue(app.buttons["Reset Grain"].isEnabled)
        app.buttons["56 mm"].tap()
        XCTAssertTrue(app.buttons["56 mm"].isSelected)
        capture("Finish")
        app.buttons["Reset Grain"].tap()
        XCTAssertEqual(grain.value as? String, "0.70")
        app.buttons["Reset"].tap()
        XCTAssertTrue(app.buttons["36 mm"].isSelected)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        app.buttons["Export"].tap()
        XCTAssertTrue(app.buttons["Save or share"].waitForExistence(timeout: 3))
        app.buttons["format-JPEG"].tap()
        XCTAssertTrue(app.staticTexts["8-bit sRGB"].exists)
        app.buttons["Recipe off"].tap()
        XCTAssertTrue(app.buttons["Recipe off"].isSelected)
        capture("Export")
    }

    func testTouchWorkflow() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try XCTSkipIf(app.buttons["Files"].exists, "Pass example originals to prepare.sh for gesture tests")
        let photo = app.descendants(matching: .any)["photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["proof-2"].waitForExistence(timeout: 8))
        capture("Touch")
        let exposure = app.buttons["film_ev"]
        let undo = app.buttons["Undo"]
        XCTAssertFalse(undo.isEnabled)
        app.buttons["Fine range"].tap()
        let brighter = app.buttons["proof-3"]
        brighter.tap()
        XCTAssertTrue(exposure.label.contains("0.50"))
        XCTAssertTrue(brighter.isSelected)
        XCTAssertTrue(brighter.label.contains("0.50"))
        XCTAssertTrue(app.buttons["proof-2"].label.contains("0.00"))
        let ruler = app.descendants(matching: .any)["ruler"]
        let mid = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.5))
        let target = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.5))
        mid.press(forDuration: 0.1, thenDragTo: target)
        XCTAssertTrue(exposure.label.contains("0.35"), exposure.label)
        XCTAssertTrue((ruler.value as? String ?? "").contains("0.35"))
        XCTAssertTrue(brighter.label.contains("0.50"))
        capture("Scrub")
        undo.tap()
        XCTAssertTrue(brighter.isSelected)
        app.buttons["Increase Exposure"].tap()
        XCTAssertTrue(app.buttons["proof-4"].isSelected)
        undo.tap()
        undo.tap()
        XCTAssertTrue(exposure.label.contains("0.00"))
        let dark = app.buttons["proof-1"]
        dark.press(forDuration: 0.25, thenDragTo: brighter)
        XCTAssertTrue(exposure.label.contains("+0.50"))
        undo.tap()
        dark.press(forDuration: 0.25, thenDragTo: photo)
        XCTAssertFalse(undo.isEnabled)
        app.buttons["warmth"].tap()
        XCTAssertTrue(app.buttons["warmth"].isSelected)
        app.buttons["Fine range"].tap()
        app.buttons["proof-3"].tap()
        XCTAssertTrue(app.buttons["warmth"].label.contains("0.10"))
        app.buttons["lab"].tap()
        let lock = app.buttons["Lock Exposure total"]
        XCTAssertTrue(lock.waitForExistence(timeout: 2))
        app.buttons["Lab Tech off"].tap()
        XCTAssertFalse(app.buttons["intent-portrait"].exists)
        app.buttons["Lab Tech on"].tap()
        app.buttons["intent-portrait"].tap()
        XCTAssertTrue(app.buttons["intent-portrait"].isSelected)
        app.buttons["Meter at brackets"].tap()
        XCTAssertTrue(app.buttons["Clear selection"].exists)
        app.buttons["Clear selection"].tap()
        app.buttons["intent-auto"].tap()
        capture("Readings")
        lock.tap()
        XCTAssertTrue(app.buttons["Unlock Exposure total"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        app.buttons["film_ev"].tap()
        app.buttons["film_ev"].tap()
        XCTAssertTrue(app.buttons["Unlock total"].isEnabled)
        app.buttons["Apply"].tap()
        app.buttons["warmth"].tap()
        app.buttons["stocks"].tap()
        let slide = app.buttons["ektachrome100"]
        XCTAssertTrue(slide.waitForExistence(timeout: 2))
        capture("Films")
        app.buttons["stock-detail"].tap()
        XCTAssertTrue(app.buttons["stock-detail"].isSelected)
        capture("StockDetail")
        slide.tap()
        XCTAssertFalse(app.buttons["print_ev"].exists)
        app.buttons["Compare"].tap()
        app.buttons["Lab Tech"].tap()
        capture("Compare")
        app.buttons["Test strips"].tap()
        app.buttons["trial-2"].tap()
        XCTAssertTrue(app.buttons["Develop"].isSelected)
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Hide tools"].tap()
        XCTAssertTrue(app.buttons["Show tools"].exists)
        app.buttons["Show tools"].tap()
        XCTAssertTrue(app.buttons["film_ev"].exists)
        capture("Rotated")
        if app.buttons["Hide detail"].exists {
            app.buttons["Hide detail"].tap()
            app.buttons["Detail"].tap()
            XCTAssertTrue(app.buttons["Hide detail"].exists)
        }
        app.buttons["Photographs"].tap()
        capture("Roll")
        app.buttons["actions-0"].tap()
        XCTAssertTrue(app.buttons["Reset edits"].exists)
        app.buttons["actions-0"].tap()
        let second = app.buttons["frame-1"]
        if second.exists {
            second.tap()
            XCTAssertFalse(undo.isEnabled)
            capture("PortraitTouch")
            app.buttons["stocks"].tap()
            XCTAssertTrue(app.buttons["ektachrome100"].waitForExistence(timeout: 3))
            capture("PortraitStock")
            app.buttons["negative"].tap()
            app.buttons["Photographs"].tap()
            app.buttons["frame-0"].tap()
            XCTAssertTrue(undo.isEnabled)
        }
    }
}
