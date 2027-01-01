import XCTest

@MainActor final class DocumentUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--document-probe"]
        app.launch()
        XCTAssertTrue(app.buttons["Markdown"].waitForExistence(timeout: 10))
    }

    private func checkDocumentSize(_ page: XCUIElement, filename: String) {
        // Compare to the app's window so this also covers a resized iPad.
        let window = app.windows.firstMatch.frame
        let bar = app.navigationBars[filename].frame
        let document = page.frame
        XCTAssertGreaterThanOrEqual(document.width, window.width * 0.90)
        XCTAssertGreaterThanOrEqual(document.maxY - bar.minY, window.height * 0.80)
    }

    func testMarkdownPreviewSourceAndDraft() {
        app.buttons["Markdown"].tap()
        XCTAssertTrue(app.navigationBars["Release.md"].waitForExistence(timeout: 5))
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Session handoff"].waitForExistence(timeout: 8))
        checkDocumentSize(page, filename: "Release.md")
        XCTAssertTrue(page.staticTexts["Device"].exists)
        XCTAssertFalse(app.textFields["Line"].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["Source"].tap()
        XCTAssertTrue(app.staticTexts["Line 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["# Session handoff"].exists)
        app.buttons["Edit"].firstMatch.tap()
        let editor = app.textViews["file.contents"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.03)).tap()
        editor.typeText("New draft")
        app.buttons["Preview"].firstMatch.tap()
        XCTAssertTrue(page.staticTexts.matching(NSPredicate(format: "label CONTAINS 'New draft'")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Save"].exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Discard edits"].waitForExistence(timeout: 4))
    }

    func testReadAndSelectWhileSessionUpdates() {
        app.buttons["Markdown"].tap()
        let page = app.webViews.firstMatch
        let title = page.staticTexts["Session handoff"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.press(forDuration: 0.8)
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        title.tap()
        page.swipeUp()
        page.swipeUp()
        XCTAssertFalse(title.isHittable)
        XCTAssertFalse(title.wait(for: \.isHittable, toEqual: true, timeout: 1.5))
    }

    func testReaderConfirmsWebLinks() {
        app.buttons["Markdown"].tap()
        let page = app.webViews.firstMatch
        let link = page.links["View details"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        if !link.isHittable { page.swipeUp(velocity: .slow) }
        link.tap()
        XCTAssertTrue(app.navigationBars["Open link"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["https://example.org/details"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Release.md"].waitForExistence(timeout: 5))
    }

    func testTapHTMLInMouseMode() {
        if app.buttons["sidebar.find"].exists { app.buttons["Toggle sidebar"].tap() }
        for (name, filename) in [("HTML", "Report.html"), ("Named file", "报告 v2.HTML")] {
            app.buttons[name].tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.36))
                .withOffset(CGVector(dx: 49, dy: 0)).tap()
            XCTAssertTrue(app.navigationBars[filename].waitForExistence(timeout: 5))
            let page = app.webViews.firstMatch
            XCTAssertTrue(page.staticTexts["Build performance"].waitForExistence(timeout: 8))
            checkDocumentSize(page, filename: filename)
            XCTAssertTrue(page.staticTexts["98.4%"].exists)
            XCTAssertFalse(page.staticTexts["Script executed"].exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertTrue(app.buttons["About static preview"].exists)
            app.buttons["Source"].tap()
            XCTAssertTrue(app.staticTexts["<!doctype html>"].waitForExistence(timeout: 5))
            if name == "Named file" {
                XCTAssertTrue(app.staticTexts["Line 4"].exists)
                // A session update between touch-down and touch-up must not
                // reset either selection while switching back and forth.
                app.buttons["Static preview"].tap()
                XCTAssertTrue(page.staticTexts["98.4%"].waitForExistence(timeout: 5))
                app.buttons["Source"].tap()
                XCTAssertTrue(app.staticTexts["Line 4"].waitForExistence(timeout: 5))
            } else {
                app.buttons["File actions"].tap()
                app.buttons["File reference"].firstMatch.tap()
                XCTAssertTrue(app.navigationBars["File reference"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["Report.html"].exists)
                XCTAssertTrue(app.staticTexts["/project/Report.html"].exists)
                app.buttons["View or edit over SFTP"].firstMatch.tap()
                XCTAssertTrue(page.staticTexts["Build performance"].waitForExistence(timeout: 8))
                checkDocumentSize(page, filename: filename)
            }
            app.buttons["Close"].tap()
            XCTAssertTrue(app.staticTexts["No click"].waitForExistence(timeout: 5))
        }
    }

    func testRemoteFilesDocumentSizeAndReturn() {
        if app.buttons["Remote files"].exists {
            app.buttons["Remote files"].tap()
        } else {
            app.buttons["Command palette"].tap()
            let files = app.buttons["palette.Remote files"]
            XCTAssertTrue(files.waitForExistence(timeout: 5))
            files.tap()
        }
        let browser = app.navigationBars["Remote files"]
        XCTAssertTrue(browser.waitForExistence(timeout: 5))
        let browserWidth = browser.frame.width
        for name in ["Notes.md", "Report.htm", "Plain.txt"] {
            let file = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 5))
            file.tap()
            let bar = app.navigationBars[name]
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            if name == "Plain.txt" {
                XCTAssertTrue(app.staticTexts["Window preview"].waitForExistence(timeout: 5))
                XCTAssertEqual(bar.frame.width, browserWidth, accuracy: 2)
            } else {
                let page = app.webViews.firstMatch
                XCTAssertTrue(page.staticTexts["Window preview"].waitForExistence(timeout: 8))
                checkDocumentSize(page, filename: name)
            }
            bar.buttons["Close"].tap()
            XCTAssertTrue(browser.waitForExistence(timeout: 5))
            XCTAssertTrue(file.waitForExistence(timeout: 5))
        }
    }
}

@MainActor final class BrowserUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--link-probe"]
        app.launch()
        XCTAssertTrue(app.buttons["OSC 8"].waitForExistence(timeout: 10))
        if app.buttons["sidebar.find"].exists { app.buttons["Toggle sidebar"].tap() }
    }

    func testLinksInMouseMode() {
        for (mode, target) in [("OSC 8", "https://example.org/review?x=1&y=2"), ("Plain URL", "http://example.org/issue/3")] {
            app.buttons[mode].tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.36))
                .withOffset(CGVector(dx: 54, dy: 0)).tap()
            XCTAssertTrue(app.navigationBars["Open link"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[target].exists)
            let local = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open on this i'")).firstMatch
            XCTAssertTrue(local.isHittable)
            local.tap()
            XCTAssertTrue(app.staticTexts["opened"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["opened"].label, target)
            XCTAssertTrue(app.staticTexts["No click"].exists)
        }
    }

    func testForwardBrowserRequests() {
        app.buttons["Agent"].firstMatch.tap()
        let toggle = app.switches["Forward browser requests"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Request"].tap()
        XCTAssertTrue(app.navigationBars["Open link"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'returns to localhost'")).firstMatch.exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["opened"].label, "None")
        app.buttons["Agent"].firstMatch.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
    }
}

@MainActor final class TouchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--touch-probe"]
        app.launch()
        XCTAssertTrue(app.buttons["Mouse"].waitForExistence(timeout: 10))
    }

    private func read() -> String {
        app.buttons["Read"].tap()
        let trace = app.staticTexts["trace"].label
        print("Touch trace: \(trace)")
        return trace
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private var impacts: String? { app.staticTexts["selection"].value as? String }

    private func drag(_ from: CGFloat, _ to: CGFloat, velocity: XCUIGestureVelocity = .slow) {
        point(0.5, from).press(forDuration: 0.06, thenDragTo: point(0.57, to),
                               withVelocity: velocity, thenHoldForDuration: 0.1)
    }

    private func checkScrollback() throws {
        let before = try XCTUnwrap(read().split(separator: " ").last.flatMap { Int($0) })
        drag(0.40, 0.72)
        let after = read()
        XCTAssertTrue(after.hasPrefix("plain "))
        XCTAssertFalse(after.contains("ESC"))
        XCTAssertLessThan(try XCTUnwrap(after.split(separator: " ").last.flatMap { Int($0) }), before)
        app.buttons["Append output"].tap()
        XCTAssertEqual(read(), after, "New output must not pull a reader away from scrollback")
    }

    private func checkWheel(_ code: Int, inline: Bool = false) {
        let trace = read()
        let buffer = inline ? "[1-9][0-9]*" : "0"
        // Each packet must be a wheel press on the original cell. A stray
        // mouse-down, drag or release is enough for Codex to select output.
        let pattern = #"^plain \#(buffer) (ESC\[<\#(code);[1-9]\d*;[1-9]\d*M)\1*$"#
        XCTAssertNotNil(trace.range(of: pattern, options: .regularExpression), trace)
    }

    func testWheelAndScrollback() throws {
        app.buttons["Mouse"].tap()
        drag(0.40, 0.72)
        checkWheel(64)
        drag(0.72, 0.40, velocity: .fast)
        checkWheel(65)
        app.buttons["Shell"].tap()
        try checkScrollback()
    }

    func testInlineMouseReporting() {
        app.buttons["Inline"].tap()
        drag(0.4, 0.72)
        checkWheel(64, inline: true)
    }

    func testQuickFlick() {
        app.buttons["Mouse"].tap()
        point(0.5, 0.34).press(forDuration: 0.03, thenDragTo: point(0.5, 0.74),
                               withVelocity: .fast, thenHoldForDuration: 0)
        checkWheel(64)
        XCTAssertEqual(app.staticTexts["trace"].value as? String,
                       UIAccessibility.isReduceMotionEnabled ? "Direct" : "Coasted")
        XCTAssertEqual(impacts, "None")
    }

    func testDisabledMouseReporting() throws {
        app.buttons["Disabled"].tap()
        try checkScrollback()
    }

    func testFocusedTap() {
        app.buttons["Mouse"].tap()
        point(0.3, 0.4).tap() // The first tap may focus the terminal.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        _ = read()
        point(0.6, 0.4).tap()
        // Single taps wait for the double and triple tap recognizers.
        let received = app.buttons.matching(NSPredicate(format: "label == 'Read' AND value == 'Received'")).firstMatch
        XCTAssertTrue(received.waitForExistence(timeout: 4))
        let trace = read()
        let click = #"^plain 0 ESC\[<0;(\d+;\d+)MESC\[<0;\1m$"#
        XCTAssertNotNil(trace.range(of: click, options: .regularExpression), trace)
    }

    func testHorizontalMouseDrag() {
        app.buttons["Mouse"].tap()
        point(0.25, 0.48).press(forDuration: 0.06, thenDragTo: point(0.76, 0.49))
        let trace = read()
        XCTAssertTrue(trace.hasPrefix("plain 0 ESC[<0;"), trace)
        XCTAssertTrue(trace.contains("ESC[<32;"), trace)
        XCTAssertTrue(trace.hasSuffix("m"), trace)
    }

    private func word(at offset: CGFloat = 28) -> XCUICoordinate {
        point(0, 0.44).withOffset(CGVector(dx: offset, dy: 0))
    }

    func testLongPressSelection() {
        app.buttons["Mouse"].tap()
        word().press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Share selection"].exists)
        XCTAssertTrue(app.buttons["Save as snippet"].isHittable)
        XCTAssertEqual(app.staticTexts["selection"].label, "sample")
        XCTAssertEqual(impacts, "began")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let menu = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Select All'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Copy"].firstMatch.exists)
        app.buttons["Clear selection"].tap()
        XCTAssertTrue(app.buttons["Toggle keyboard"].waitForExistence(timeout: 3))
        XCTAssertEqual(read().trimmingCharacters(in: .whitespaces), "plain 0")
        drag(0.4, 0.65)
        checkWheel(64)
        XCTAssertEqual(impacts, "began")
    }

    func testSelectionHapticsSetting() {
        app.buttons["Mouse"].tap()
        let toggle = app.buttons["Toggle haptics"]
        XCTAssertEqual(toggle.value as? String, "On")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "Off")
        word().press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["selection"].label, "sample")
        XCTAssertEqual(impacts, "None")
        app.buttons["Clear selection"].tap()
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "On")
        for expected in ["began", "began,began"] {
            word().press(forDuration: 0.9)
            XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
            XCTAssertEqual(impacts, expected)
            app.buttons["Clear selection"].tap()
        }
    }

    func testLongPressWideText() {
        word(at: 11).press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        let text = app.staticTexts["selection"].label
        XCTAssertTrue(text.hasPrefix("中"), text)
        XCTAssertFalse(text.contains("\u{0}"), text)
        XCTAssertEqual(impacts, "began")
    }

    func testLongPressAcrossLines() {
        app.buttons["Mouse"].tap()
        let end = word(at: 120).withOffset(CGVector(dx: 0, dy: 64))
        word().press(forDuration: 0.9, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        let selected = app.staticTexts["selection"].label
        XCTAssertGreaterThan(selected.components(separatedBy: "sample").count, 2, selected)
        XCTAssertEqual(impacts, "began")
        XCTAssertEqual(read().trimmingCharacters(in: .whitespaces), "selected 0")
    }

    func testSwipeOutsideSelection() {
        app.buttons["Mouse"].tap()
        word().press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        // Stay below the system edit menu, which can appear under the word.
        drag(0.65, 0.79)
        checkWheel(64)
        XCTAssertFalse(app.buttons["Clear selection"].exists)
    }

    func testLongPressOnBlankSpace() {
        app.buttons["Mouse"].tap()
        point(0.84, 0.46).press(forDuration: 0.9)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste'")).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Clear selection"].exists)
        XCTAssertEqual(impacts, "None")
    }

    func testLongPressFromBlankSpaceIntoText() {
        app.buttons["Mouse"].tap()
        word(at: 265).press(forDuration: 0.9, thenDragTo: word(at: 35),
                            withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["selection"].label.contains("terminal"))
        XCTAssertEqual(impacts, "changed")
    }

    func testSelectionHandle() {
        app.buttons["Mouse"].tap()
        word().press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["selection"].label, "sample")
        word(at: 48).press(forDuration: 0.06, thenDragTo: word(at: 135),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
        let text = app.staticTexts["selection"].label
        XCTAssertTrue(text.contains("sample terminal"), text)
        XCTAssertEqual(impacts, "began")
        XCTAssertEqual(read().trimmingCharacters(in: .whitespaces), "selected 0")
    }

    func testLongPressDrag() {
        app.buttons["Mouse"].tap()
        word().press(forDuration: 0.9, thenDragTo: word(at: 126),
                     withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(app.buttons["Clear selection"].waitForExistence(timeout: 3))
        let selected = app.staticTexts["selection"].label
        XCTAssertTrue(selected.contains("sample terminal"), selected)
        XCTAssertEqual(impacts, "began")
        XCTAssertEqual(read().trimmingCharacters(in: .whitespaces), "selected 0")
    }
}
