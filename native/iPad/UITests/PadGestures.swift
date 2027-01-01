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

    private var singles: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'single-'"))
    }

    private func openExample() throws {
        let first = singles.firstMatch
        if !first.waitForExistence(timeout: 5) {
            try XCTSkipIf(app.buttons["Files"].exists, "Pass example originals to prepare.sh for gesture tests")
            XCTFail("Library did not open")
            return
        }
        first.tap()
    }

    func testEditingStages() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()
        func button(_ id: String) -> XCUIElement {
            let item = app.buttons[id]
            if !item.exists || !item.isHittable {
                XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
            }
            return item
        }
        XCTAssertTrue(button("film_ev").label.contains("Film Exposure"))
        XCTAssertFalse(app.buttons["warmth"].exists)
        XCTAssertFalse(app.buttons["print_ev"].exists)
        XCTAssertTrue(button("stage-develop").isSelected)
        XCTAssertTrue(button("open-scan").label.contains("Finish"))
        XCTAssertTrue(button("proof-2").isSelected)
        let proof = button("proof-2").frame
        XCTAssertFalse(app.buttons["film-calibration"].exists)
        capture("Develop landscape")
        button("current-output").tap()
        XCTAssertTrue(button("stage-output").isSelected)
        XCTAssertTrue(button("print_ev").label.contains("Print Exposure"))
        XCTAssertFalse(app.buttons["film_ev"].exists)
        XCTAssertTrue(button("warmth").isEnabled)
        XCTAssertTrue(button("tint").isEnabled)
        XCTAssertTrue(button("Export").isEnabled)
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        XCTAssertEqual(button("proof-2").frame, proof)
        capture("Output landscape")
        button("output-menu").tap()
        XCTAssertTrue(button("Crystal Archive").isEnabled)
        capture("Output menu")
        button("Kodak 2383").tap()
        XCTAssertTrue(button("print_ev").label.contains("Printer Exposure"))
        button("output-menu").tap()
        button("Lab Scan M").tap()
        XCTAssertTrue(button("print_ev").label.contains("Scan Balance"))
        button("proof-3").tap()
        XCTAssertTrue(button("print_ev").label.contains("0.50"))
        button("Undo").tap()
        XCTAssertTrue(button("print_ev").label.contains("0.00"))
        button("output-menu").tap()
        button("Endura").tap()
        button("output-menu").tap()
        button("Compare 5").tap()
        XCTAssertTrue(button("scan-compare-outputs").isSelected)
        XCTAssertTrue(button("scan-outputs-compare-saved").isSelected)
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 22))
        capture("Output comparison")
        button("scan-output-tile-crystal_archive").tap()
        button("scan-cancel").tap()
        button("Discard").tap()
        XCTAssertTrue(button("output-menu").label.contains("Endura"))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(button("output-menu").label.contains("Endura"))
        XCTAssertTrue(button("Export").isEnabled)
        capture("Output portrait")
        button("stage-develop").tap()
        XCTAssertTrue(button("film_ev").label.contains("0.00"))
        button("stocks").tap()
        button("ektachrome100").tap()
        XCTAssertTrue(button("film-calibration").isEnabled)
        XCTAssertFalse(app.buttons["warmth"].exists)
        XCTAssertFalse(app.buttons["tint"].exists)
        button("stage-output").tap()
        XCTAssertTrue(button("output-lightbox").isSelected)
        button("output-lab_scan").tap()
        XCTAssertTrue(button("output-lab_scan").isSelected)
        XCTAssertFalse(app.buttons["print_ev"].exists)
        XCTAssertTrue(button("Export").isEnabled)
        capture("Output slide")
        button("open-scan").tap()
        XCTAssertTrue(button("scan-control-exposure").label.contains("Digital Exposure"))
        button("scan-cancel").tap()
        XCTAssertTrue(button("output-lab_scan").isSelected)
        button("Undo").tap()
        XCTAssertTrue(button("output-lightbox").isSelected)
    }

    func testDevelopRailControls() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()

        let elements = app.descendants(matching: .any)
        func checkPopover(_ id: String) {
            let button = app.buttons[id]
            let plot = elements[id + "-plot"]
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
            XCTAssertFalse(plot.exists, id)
            button.tap()
            XCTAssertTrue(plot.waitForExistence(timeout: 5), id)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.12)).tap()
            XCTAssertTrue(plot.waitForNonExistence(timeout: 5), id)
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
        }
        checkPopover("exposure-curve")
        checkPopover("stock-spectrum")

        let grain = elements["rail-effect-grain"]
        if !grain.isHittable { app.buttons["stocks"].swipeUp() }
        XCTAssertTrue(grain.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let initial = try XCTUnwrap(grain.value as? String)
        grain.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: grain.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5)))
        XCTAssertNotEqual(try XCTUnwrap(grain.value as? String), initial)
        app.buttons["Undo"].tap()
        XCTAssertEqual(grain.value as? String, initial)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["stocks"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.buttons["stocks"].tap()
        checkPopover("stock-spectrum")
    }

    func testSlideFilmCalibration() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()
        let buttons = app.buttons
        buttons["stocks"].tap()
        buttons["ektachrome100"].tap()
        let calibration = buttons["film-calibration"]
        XCTAssertTrue(calibration.waitForExistence(timeout: 5))
        XCTAssertEqual(calibration.value as? String, "Default")
        let photo = app.descendants(matching: .any)["photo"]
        let frame = photo.frame
        let proof = buttons["proof-2"].frame
        capture("Slide Develop landscape")
        calibration.tap()
        let warmth = buttons["warmth"], tint = buttons["tint"]
        XCTAssertTrue(warmth.isSelected)
        XCTAssertEqual(buttons["proof-2"].frame, proof)
        for i in 0..<5 { XCTAssertTrue(buttons["proof-\(i)"].isHittable) }
        buttons["proof-3"].tap()
        XCTAssertTrue(warmth.label.contains("+0.10"))
        capture("Calibration landscape")
        warmth.tap()
        buttons["Lock total"].tap()
        warmth.tap()
        XCTAssertTrue(buttons["Unlock total"].isEnabled)
        buttons["Unlock total"].tap()
        tint.tap()
        buttons["Increase Tint"].tap()
        XCTAssertTrue(tint.label.contains("+0.05"))
        buttons["Undo"].tap()
        XCTAssertTrue(tint.label.contains("0.00"))
        tint.tap()
        buttons["Add one hundredth"].tap()
        buttons["Apply"].tap()
        XCTAssertTrue(tint.label.contains("+0.01"))
        buttons["back-to-exposure"].tap()
        XCTAssertEqual(calibration.value as? String, "Adjusted")
        XCTAssertTrue(buttons["film_ev"].label.contains("0.00"))
        capture("Slide adjusted landscape")
        buttons["stage-output"].tap()
        XCTAssertTrue(buttons["output-lightbox"].isSelected)
        XCTAssertEqual(photo.frame, frame)
        capture("Slide Output landscape")
        XCUIDevice.shared.orientation = .portrait
        buttons["output-lab_scan"].tap()
        XCTAssertTrue(buttons["output-lab_scan"].isSelected)
        let portraitFrame = photo.frame
        capture("Slide Output portrait")
        buttons["stage-develop"].tap()
        XCTAssertEqual(photo.frame, portraitFrame)
        XCTAssertEqual(calibration.value as? String, "Adjusted")
        capture("Slide Develop portrait")
        calibration.tap()
        XCTAssertTrue(tint.label.contains("+0.01"))
        XCTAssertTrue(warmth.label.contains("+0.10"))
        capture("Calibration portrait")
        buttons["back-to-exposure"].tap()
        XCTAssertTrue(buttons["film_ev"].isSelected)
    }

    func testScanLayouts() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()

        func button(_ id: String) -> XCUIElement {
            let item = app.buttons[id]
            if !item.exists || !item.isHittable {
                XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 12), id)
            }
            return item
        }
        func checkDetailTools() {
            let zoom = button("scan-zoom-1to1")
            let fit = button("scan-zoom-fit")
            XCTAssertTrue(fit.isSelected)
            zoom.tap()
            XCTAssertTrue(zoom.wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertEqual(button("scan-detail-toggle-1to1").label, "Fit")
            capture("Scan landscape native detail")
            button("scan-detail-toggle-1to1").tap()
            XCTAssertTrue(fit.wait(for: \.isSelected, toEqual: true, timeout: 5))
            button("scan-detail-toggle-1to1").tap()
            XCTAssertTrue(zoom.wait(for: \.isSelected, toEqual: true, timeout: 5))
            fit.tap()
            XCTAssertTrue(fit.wait(for: \.isSelected, toEqual: true, timeout: 5))

            let pin = button("scan-pin-secondary")
            pin.tap()
            XCTAssertTrue(pin.label.contains("Clear 2nd"), pin.label)
            // Place the second bracket left of the centered crop on the landscape canvas.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.46)).tap()
            capture("Scan landscape second crop")
            pin.tap()
            XCTAssertTrue(pin.label.contains("Pin 2nd detail"), pin.label)
        }
        func checkTabs(_ layout: String) {
            XCTAssertTrue(button("scan-apply").isEnabled)
            XCTAssertTrue(button("scan-cancel").isEnabled)
            for tab in ["tone", "color", "detail", "inspect"] {
                let item = button("scan-tab-\(tab)")
                if !item.isSelected { item.tap() }
                XCTAssertTrue(item.wait(for: \.isSelected, toEqual: true, timeout: 5), tab)
                capture("Scan \(layout) \(tab)")
                if layout == "landscape" && tab == "detail" { checkDetailTools() }
            }
            button("scan-tab-tone").tap()
        }

        button("open-scan").tap()
        XCTAssertTrue(button("scan-control-exposure").isSelected)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        button("scan-guide").tap()
        let done = button("scan-guide-done")
        capture("Scan guide")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        checkTabs("landscape")
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(button("scan-active-numeric").isEnabled)
        XCTAssertTrue(button("scan-zoom-1to1").isEnabled)
        button("scan-tab-color").tap()
        button("scan-tab-tone").tap()

        button("scan-open-proofs").tap()
        button("save-named-proof-button").tap()
        button("Pin & Compare").tap()
        XCTAssertTrue(button("scan-compare-pinned").isSelected)
        capture("Scan landscape pinned")
        for mode in ["original", "wipe", "adjusted"] {
            let item = button("scan-compare-\(mode)")
            item.tap()
            XCTAssertTrue(item.wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertTrue(button("scan-zoom-fit").isEnabled)
        }
        button("scan-compare-pinned").tap()
        XCTAssertFalse(app.buttons["scan-zoom-fit"].exists)
        button("scan-compare-adjusted").tap()

        button("scan-compare-outputs").tap()
        for output in ["endura", "crystal_archive", "kodak_2383", "lab_scan_m"] {
            XCTAssertTrue(button("scan-output-tile-\(output)").isEnabled)
        }
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 25))
        capture("Scan landscape outputs")
        let endura = button("scan-output-tile-endura")
        let alternate = button("scan-output-tile-crystal_archive")
        alternate.tap()
        XCTAssertTrue(alternate.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(endura.isSelected)
        endura.tap()
        XCTAssertTrue(endura.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(alternate.isSelected)
        button("scan-compare-adjusted").tap()
        XCTAssertTrue(app.buttons["scan-output-tile-endura"].waitForNonExistence(timeout: 5))

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(button("scan-deck-toggle").isEnabled)
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
        checkTabs("portrait")
        button("scan-deck-toggle").tap()
        XCTAssertTrue(app.buttons["scan-active-numeric"].waitForNonExistence(timeout: 4))
        button("scan-deck-toggle").tap()

        button("scan-active-numeric").tap()
        button("scan-precision-increase").tap()
        capture("Scan portrait precision")
        button("scan-precision-apply").tap()
        XCTAssertTrue(button("scan-undo").isEnabled)
        let exposure = button("scan-control-exposure")
        XCTAssertTrue(exposure.label.contains("+0.01"), exposure.label)
        button("scan-apply").tap()
        let reopen = button("open-scan")
        XCTAssertEqual(reopen.label, "Finish, active")
        reopen.tap()
        XCTAssertTrue(button("scan-control-exposure").label.contains("+0.01"))
        button("scan-cancel").tap()
        XCTAssertTrue(button("open-scan").isEnabled)
    }

    func testLensMount() throws {
        app.launch()
        try openExample()
        app.buttons["stocks"].tap()
        app.buttons["ektachrome100"].tap()
        app.buttons["stocks"].tap()
        if app.buttons["Film Settings"].exists { app.buttons["Film Settings"].tap() }
        let amber = app.buttons["filter-85B"]
        XCTAssertTrue(amber.waitForExistence(timeout: 5))
        capture("Bare lens")
        amber.tap()
        XCTAssertTrue(amber.isSelected)
        let blue = app.buttons["filter-80A"]
        let lens = app.buttons["filter-81A"].coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: -0.8))
        blue.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.15, thenDragTo: lens)
        XCTAssertTrue(blue.isSelected)
        let miss = app.buttons["filter-82A"]
        miss.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.1, thenDragTo: app.staticTexts["SPECTRAL FILTERS"]
                .coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        XCTAssertTrue(blue.isSelected)
        capture("Blue conversion")
        app.buttons["remove-filter"].tap()
        XCTAssertFalse(blue.isSelected)
        XCTAssertTrue(app.staticTexts["Bare lens"].exists)
        // The settings popover occupies the left side in portrait.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.1)).tap()
        XCTAssertTrue(app.buttons["Undo"].wait(for: \.isHittable, toEqual: true, timeout: 3))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["stocks"].label.contains("80A"))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["stocks"].label.contains("85B"))
    }

    func testCrop() throws {
        app.launch()
        try openExample()
        app.buttons["Crop"].tap()
        let apply = app.buttons["Apply"]
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        app.buttons["Free"].tap()
        app.buttons["1:1"].tap()
        capture("Square crop")
        apply.tap()
        XCTAssertTrue(app.buttons["Undo"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Redo"].isEnabled)
    }

    func testStockLab() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()
        app.buttons["stocks"].tap()
        app.buttons["open-stock-lab"].tap()
        let variation = app.buttons["lab-choice-0"]
        XCTAssertTrue(variation.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Layers"].isSelected)
        XCTAssertTrue(app.buttons["lab-choice-2"].isSelected)
        capture("Layers")
        XCUIDevice.shared.orientation = .portrait
        capture("Layers portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        variation.tap()
        let apply = app.buttons["Apply"]
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        apply.tap()
        XCTAssertTrue(app.buttons["stocks"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["stocks"].label.contains("Draft"))
    }

    func testPhotographs() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()
        XCTAssertTrue(app.buttons["Add to roll"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["frame-counter"].exists)
        app.buttons["Increase Film Exposure"].tap()
        app.buttons["Pick frame"].tap()
        app.buttons["Photographs"].tap()
        try XCTSkipUnless(singles.count >= 2, "Supply two examples")
        capture("Singles")
        app.buttons["New roll"].tap()
        let create = app.buttons["Create"]
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'choose-'"))
        choices.element(boundBy: 0).tap()
        choices.element(boundBy: 1).tap()
        create.tap()
        let first = app.buttons["frame-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        capture("Contact")
        app.buttons["Picks"].firstMatch.tap()
        XCTAssertTrue(first.exists)
        XCTAssertFalse(app.buttons["frame-1"].exists)
        app.buttons["All frames"].firstMatch.tap()
        app.buttons["resume"].tap()
        let counter = app.buttons["frame-counter"]
        XCTAssertTrue(counter.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["film_ev"].label.contains("0.50"))
        let main = app.descendants(matching: .any)["photo"]
        let start = main.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        start.tap()
        start.press(forDuration: 0.15, thenDragTo: main.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.7)))
        XCTAssertFalse(app.buttons["Previous frame"].isEnabled, "Moving the brackets should never advance the roll")
        app.buttons["stocks"].tap()
        app.buttons["ektachrome100"].tap()
        counter.tap()
        XCTAssertTrue(app.buttons["Frame 2"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Frame 1"].isSelected)
        XCTAssertFalse(app.buttons["Frame 2"].isSelected)
        capture("Filmstrip")
        app.buttons["Frame 2"].tap()
        XCTAssertTrue(app.buttons["Previous frame"].isEnabled)
        let photo = app.descendants(matching: .any)["photo"]
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.26))
            .press(forDuration: 0.08, thenDragTo: photo.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.26)))
        XCTAssertFalse(app.buttons["Previous frame"].isEnabled)
        app.buttons["Next frame"].tap()
        app.buttons["Photographs"].tap()
        app.buttons["roll-stock"].tap()
        app.buttons["neutral"].tap()
        XCTAssertTrue(app.buttons["1 override"].waitForExistence(timeout: 4))
        app.buttons["resume"].tap()
        XCTAssertTrue(app.buttons["Previous frame"].isEnabled)
        app.buttons["Previous frame"].tap()
        XCTAssertTrue(app.buttons["stocks"].label.contains("Ektachrome"))
        app.buttons["stocks"].tap()
        app.buttons["follow-roll"].tap()
        XCTAssertTrue(app.buttons["stocks"].label.contains("Neutral"))
        app.buttons["Photographs"].tap()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 3))
        capture("Sheet portrait")
        app.buttons["Select"].tap()
        first.tap()
        app.buttons["Make single"].tap()
        app.buttons["Move to Singles"].tap()
        XCTAssertTrue(singles.firstMatch.waitForExistence(timeout: 4))
        singles.firstMatch.tap()
        XCTAssertFalse(counter.exists)
        XCTAssertTrue(app.buttons["film_ev"].label.contains("0.50"))
        XCTAssertTrue(app.buttons["Unpick frame"].exists)
    }

    func testImportSources() throws {
        app.launchArguments.append("-EmptyRoll")
        app.launch()
        XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 5))
        app.buttons["Import"].tap()
        XCTAssertTrue(app.buttons["Software credits"].waitForExistence(timeout: 3))
        let files = app.buttons.matching(identifier: "Files")
        files.element(boundBy: files.count - 1).tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 6))
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Photos"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 6))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Import"].exists)
    }

    func testEmptyRoll() {
        app.launchArguments.append("-EmptyRoll")
        app.launch()
        XCTAssertTrue(app.buttons["Files"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Photos"].exists)
        XCTAssertTrue(app.staticTexts["Photographs"].exists)
        capture("Import")
    }

    func testIndependentDetail() throws {
        let prior = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = prior }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        try openExample()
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
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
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
        try openExample()
        let far = app.buttons["proof-4"]
        let ruler = app.descendants(matching: .any)["ruler"]
        XCTAssertTrue(far.waitForExistence(timeout: 6))
        XCTAssertTrue(ruler.waitForExistence(timeout: 6))
        for (axis, fineEdge, limit) in [("film_ev","1.00","3.00"), ("print_ev","1.00","2.00"), ("warmth","0.20","0.60"), ("tint","0.10","0.45")] {
            if axis == "print_ev" { app.buttons["stage-output"].tap() }
            if !app.buttons[axis].isSelected { app.buttons[axis].tap() }
            XCTAssertTrue(far.label.contains("+" + fineEdge))
            XCTAssertTrue(app.buttons["proof-0"].label.contains("-" + fineEdge))
            // Tapping the outer fine crop applies it and reveals the next fine stop.
            far.tap()
            XCTAssertTrue(app.buttons[axis].label.contains("+" + fineEdge))
            XCTAssertTrue(app.buttons["proof-3"].isSelected)
            // Dragging left on the continuous Vernier tape scrolls smoothly past the fine window to the full bound.
            let right = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5))
            let left = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
            var drags = 0
            while !app.buttons[axis].label.contains("+" + limit) && drags < 3 {
                right.press(forDuration: 0.08, thenDragTo: left)
                drags += 1
            }
            XCTAssertTrue(app.buttons[axis].label.contains("+" + limit), app.buttons[axis].label)
            XCTAssertTrue(far.label.contains("+" + limit), far.label)
            XCTAssertTrue(far.isSelected)
            if axis == "warmth" { capture("Warmth") }
            for _ in 0..<(drags + 1) { app.buttons["Undo"].tap() }
            XCTAssertTrue(app.buttons[axis].label.contains("0.00"))
        }
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
    }

    func testRAWExposureControls() throws {
        app.launch()
        try openExample()
        let exposure = app.buttons["film_ev"]
        XCTAssertTrue(exposure.waitForExistence(timeout: 8))
        exposure.tap()
        let camera = app.buttons["Camera Exposure"]
        let linear = app.buttons["Linear RAW"]
        try XCTSkipUnless(camera.waitForExistence(timeout: 3), "Use a RAW example for the exposure controls")
        XCTAssertTrue(camera.isSelected)
        XCTAssertTrue(app.buttons["Auto exposure off"].isSelected)
        let details = app.buttons["RAW details"]
        details.tap()
        let gain = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'RAW profile gain'")).firstMatch
        XCTAssertTrue(gain.waitForExistence(timeout: 3))
        details.tap()
        linear.tap()
        XCTAssertTrue(linear.isSelected)
        app.buttons["Auto exposure on"].tap()
        XCTAssertFalse(camera.isEnabled)
        app.buttons["Auto exposure off"].tap()
        XCTAssertTrue(linear.isSelected)
        camera.tap()
        XCTAssertTrue(camera.isSelected)
        app.buttons["Apply"].tap()
        app.buttons["Increase Film Exposure"].tap()
        XCTAssertTrue(exposure.label.contains("0.50"))
        exposure.tap()
        linear.tap()
        app.buttons["Auto exposure on"].tap()
        app.buttons["Reset exposure"].tap()
        XCTAssertTrue(exposure.label.contains("0.00"))
        exposure.tap()
        XCTAssertTrue(camera.isSelected)
        XCTAssertTrue(app.buttons["Auto exposure off"].isSelected)
        app.buttons["Apply"].tap()
        app.buttons["Undo"].tap()
        XCTAssertTrue(exposure.label.contains("0.50"))
        exposure.tap()
        XCTAssertTrue(linear.isSelected)
        XCTAssertTrue(app.buttons["Auto exposure on"].isSelected)
        app.buttons["Reset exposure"].tap()
    }

    func testInspect() throws {
        app.launch()
        try openExample()
        let photo = app.descendants(matching: .any)["photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        let frame = app.buttons["Actual proof pixels"]
        if frame.exists {
            frame.tap()
            app.buttons["Fit"].tap()
        }
        let center = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.doubleTap()
        XCTAssertEqual(photo.value as? String, "2.00")
        center.doubleTap()
        XCTAssertEqual(photo.value as? String, "1.00")
        photo.pinch(withScale: 1.8, velocity: 1.0)
        XCTAssertNotEqual(photo.value as? String, "1.00")
        app.buttons["Fit"].tap()
        app.buttons["film_ev"].tap()
        app.buttons["Add one hundredth"].tap()
        capture("Precision")
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.buttons["film_ev"].label.contains("0.01"))
        app.buttons["stocks"].tap()
        if app.buttons["Film Settings"].exists { app.buttons["Film Settings"].tap() }
        XCTAssertTrue(app.staticTexts["Diffusion"].waitForExistence(timeout: 3))
        let grain = app.descendants(matching: .any)["finish-Grain"]
        let low = grain.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let high = grain.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        low.press(forDuration: 0.1, thenDragTo: high)
        XCTAssertNotEqual(grain.value as? String, "1.00")
        XCTAssertTrue(app.buttons["Reset Grain"].isEnabled)
        app.buttons["56 mm"].tap()
        XCTAssertTrue(app.buttons["56 mm"].isSelected)
        capture("Finish")
        app.buttons["Reset Grain"].tap()
        XCTAssertEqual(grain.value as? String, "1.00")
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
        try openExample()
        let photo = app.descendants(matching: .any)["photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["proof-2"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Develop"].isSelected)
        XCTAssertTrue(app.buttons["proof-2"].isSelected)
        capture("Touch")
        let exposure = app.buttons["film_ev"]
        let undo = app.buttons["Undo"]
        XCTAssertFalse(undo.isEnabled)
        let brighter = app.buttons["proof-3"]
        brighter.tap()
        XCTAssertTrue(exposure.label.contains("0.50"))
        XCTAssertTrue(brighter.isSelected)
        XCTAssertTrue(brighter.label.contains("0.50"))
        XCTAssertTrue(app.buttons["proof-2"].label.contains("0.00"))
        let ruler = app.descendants(matching: .any)["ruler"]
        let mid = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.5))
        let target = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.5))
        // Dragging the Vernier tape right brings lower values under the centered needle.
        mid.press(forDuration: 0.1, thenDragTo: target)
        XCTAssertFalse(exposure.label.contains("0.50"), exposure.label)
        let scrubbed = try XCTUnwrap(ruler.value as? String)
        XCTAssertTrue(exposure.label.contains(scrubbed.replacingOccurrences(of: " EV", with: "")), "\(exposure.label) vs \(scrubbed)")
        XCTAssertTrue(brighter.label.contains("0.50"))
        capture("Scrub")
        undo.tap()
        XCTAssertTrue(brighter.isSelected)
        app.buttons["Increase Film Exposure"].tap()
        // Reaching +1.00 reveals +1.50 at proof-4 while keeping +1.00 selected at proof-3.
        XCTAssertTrue(exposure.label.contains("1.00"))
        XCTAssertTrue(app.buttons["proof-3"].isSelected)
        XCTAssertTrue(app.buttons["proof-4"].label.contains("1.50"))
        undo.tap()
        undo.tap()
        XCTAssertTrue(exposure.label.contains("0.00"))
        let dark = app.buttons["proof-1"]
        dark.press(forDuration: 0.25, thenDragTo: brighter)
        XCTAssertTrue(exposure.label.contains("+1.00"))
        undo.tap()
        dark.press(forDuration: 0.25, thenDragTo: photo)
        XCTAssertFalse(undo.isEnabled)
        app.buttons["stage-output"].tap()
        app.buttons["warmth"].tap()
        XCTAssertTrue(app.buttons["warmth"].isSelected)
        app.buttons["proof-3"].tap()
        XCTAssertTrue(app.buttons["warmth"].label.contains("0.10"))
        app.buttons["lab"].tap()
        let lock = app.buttons["Lock Film Exposure total"]
        XCTAssertTrue(lock.waitForExistence(timeout: 2))
        app.buttons["Lab Tech off"].tap()
        XCTAssertFalse(app.buttons["intent-portrait"].exists)
        app.buttons["Lab Tech on"].tap()
        app.buttons["intent-portrait"].tap()
        XCTAssertTrue(app.buttons["intent-portrait"].isSelected)
        app.buttons["Spot-meter here"].tap()
        XCTAssertTrue(app.buttons["Clear selection"].exists)
        app.buttons["Clear selection"].tap()
        app.buttons["intent-auto"].tap()
        capture("Readings")
        lock.tap()
        XCTAssertTrue(app.buttons["Unlock Film Exposure total"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        app.buttons["stage-develop"].tap()
        app.buttons["film_ev"].tap()
        XCTAssertTrue(app.buttons["Unlock total"].isEnabled)
        app.buttons["Apply"].tap()
        app.buttons["stage-output"].tap()
        XCTAssertTrue(app.buttons["warmth"].isSelected)
        app.buttons["stage-develop"].tap()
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
        app.buttons["Four up"].tap()
        capture("Four up")
        app.buttons["Film"].firstMatch.tap()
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
        singles.firstMatch.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Reset edits"].waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.92)).tap()
        let second = singles.element(boundBy: 1)
        if second.exists {
            second.tap()
            XCTAssertFalse(undo.isEnabled)
            capture("PortraitTouch")
            app.buttons["stocks"].tap()
            XCTAssertTrue(app.buttons["ektachrome100"].waitForExistence(timeout: 3))
            capture("PortraitStock")
            app.buttons["negative"].tap()
            app.buttons["Photographs"].tap()
            singles.firstMatch.tap()
            XCTAssertTrue(undo.isEnabled)
        }
    }
}
