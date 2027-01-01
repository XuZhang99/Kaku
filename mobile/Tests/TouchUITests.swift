import XCTest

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

    func testLongPressSelection() {
        app.buttons["Mouse"].tap()
        point(0.06, 0.44).press(forDuration: 1.0)
        let select = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Select'")).firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 4))
        select.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Copy'")).firstMatch.waitForExistence(timeout: 4))
    }
}
