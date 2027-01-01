import Network
import XCTest

@MainActor final class KakuMobileUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Command palette"].firstMatch.waitForExistence(timeout: 12))
    }

    private func tap(_ button: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[button].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 6), "Missing button \(button)", file: file, line: line)
        item.tap()
    }

    private func title(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[text].waitForExistence(timeout: 6), "Missing screen \(text)", file: file, line: line)
    }

    func testTailscaleNavigation() {
        let header = app.buttons["header.tailscale"]
        XCTAssertTrue(header.waitForExistence(timeout: 4))
        XCTAssertEqual(header.value as? String, "Disconnected")
        let network = app.buttons["sidebar.tailscale"]
        if app.buttons["Toggle sidebar"].exists {
            XCTAssertTrue(network.waitForExistence(timeout: 4))
            XCTAssertTrue(network.isHittable)
            XCTAssertEqual(network.label, "Tailscale")
            XCTAssertEqual(network.value as? String, header.value as? String)
            XCTAssertFalse(network.staticTexts["Off"].exists)
            let find = app.buttons["sidebar.find"].frame
            let settings = app.buttons["sidebar.settings"].frame
            let row = network.frame
            XCTAssertEqual(row.minX, find.minX, accuracy: 1)
            XCTAssertEqual(row.width, settings.width, accuracy: 1)
            XCTAssertEqual(row.midY - find.midY, settings.midY - row.midY, accuracy: 2)
            XCTAssertGreaterThanOrEqual(row.height, 44)
            XCTAssertGreaterThan(row.minY, find.maxY)
            network.tap()
            title("Tailscale")
            XCTAssertTrue(app.buttons["Connect to Tailscale"].waitForExistence(timeout: 4))
            tap("Done")
            tap("Toggle sidebar")
        }
        XCTAssertFalse(network.exists)
        tap("header.tailscale")
        title("Tailscale")
        XCTAssertTrue(app.buttons["Connect to Tailscale"].waitForExistence(timeout: 4))
    }

    func testPaletteAndSettings() {
        tap("Command palette")
        title("Commands")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("Settings")
        // After typeText the software keyboard can slide back in and move
        // the iPad sheet. A paired hardware keyboard may leave it hidden.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        tap("palette.Settings")
        title("Settings")
        tap("Font & cursor")
        title("Font & cursor")
        XCTAssertTrue(app.buttons["Reset text size"].firstMatch.waitForExistence(timeout: 3))
    }

    func testSSHAndSessions() {
        tap("New SSH connection")
        title("New SSH session")
        XCTAssertTrue(app.textFields["Host or IP address"].exists)
        tap("Private key")
        XCTAssertTrue(app.buttons["Import from Files"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Connect"].firstMatch.isEnabled)
        tap("Cancel")
        tap("Switch sessions")
        tap("Split below")
        title("Split below")
        tap("New SSH session")
        title("New SSH session")
        tap("Cancel")
        // The iPad sidebar has a dedicated Workspaces control.
        if !app.buttons["Toggle sidebar"].exists { tap("Switch sessions") }
        tap("Workspaces")
        title("Workspaces")
    }

    #if targetEnvironment(simulator)
    func testPasswordReturn() throws {
        let password = app.secureTextFields["Password (optional)"]
        func submitPassword() {
            password.tap()
            password.typeText("sample")
            // On the iOS simulator "\n" generates the keyboardReturnOrEnter press.
            app.typeKey("\n", modifierFlags: [])
        }

        tap("New SSH connection")
        title("New SSH session")
        submitPassword()
        title("New SSH session")
        XCTAssertFalse(app.buttons["Connect"].firstMatch.isEnabled)

        // Stop at the TCP handshake. No external server or credentials are needed.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = expectation(description: "Loopback listener ready")
        let connected = expectation(description: "Return starts one SSH connection")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.cancel()
            connected.fulfill()
        }
        listener.start(queue: .main)
        defer { listener.cancel() }
        wait(for: [ready], timeout: 4)
        let port = try XCTUnwrap(listener.port)

        app.terminate()
        app.launchEnvironment["KAKU_TEST_LOGIN_PORT"] = String(port.rawValue)
        app.launch()
        title("Sign in")
        XCTAssertTrue(app.buttons["Connect"].firstMatch.isEnabled)
        submitPassword()
        wait(for: [connected], timeout: 5)
        checkSession("tester@127.0.0.1")
    }

    private func openSessionMenu(many: Bool = false) -> XCUIElement {
        app.terminate()
        app.launchArguments = many ? ["--session-menu", "--many-sessions"] : ["--session-menu"]
        app.launch()
        tap("Switch sessions")
        let menu = app.collectionViews.firstMatch
        XCTAssertTrue(menu.buttons["Local"].waitForExistence(timeout: 4))
        return menu
    }

    private func scrollToMenuBottom(_ menu: XCUIElement) {
        // The system menu's collection view extends below its clipping rect.
        // Start within the visible portion on both iPhone and iPad.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = menu.frame.midX
        let start = origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.54))
        let end = origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.19))
        let settings = menu.buttons["Settings"].firstMatch
        for _ in 0..<6 {
            if settings.exists && settings.isHittable { break }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(settings.isHittable)
        let y = settings.frame.midY
        // Wait through multiple updates, including a full Tailscale polling interval.
        Thread.sleep(forTimeInterval: 2.2)
        XCTAssertTrue(settings.isHittable)
        XCTAssertEqual(settings.frame.midY, y, accuracy: 1)
    }

    private func checkSession(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        // The title can change after the system dialog finishes dismissing.
        let header = app.buttons.matching(NSPredicate(format: "label == 'Switch sessions' AND value == %@", title))
        XCTAssertTrue(header.firstMatch.waitForExistence(timeout: 4), "Expected session \(title)", file: file, line: line)
    }

    func testSessionMenuScroll() {
        let menu = openSessionMenu()
        scrollToMenuBottom(menu)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Menu-scrolled"
        shot.lifetime = .keepAlways
        add(shot)
        menu.buttons["Close session"].tap()
        let close = app.buttons["Close dev@build-1.example"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        if app.buttons["Cancel"].exists {
            tap("Cancel")
        } else {
            // A confirmation popover uses an outside tap for cancellation.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.22)).tap()
        }
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        checkSession("dev@build-1.example")
        tap("Switch sessions")
        scrollToMenuBottom(menu)
        menu.buttons["Settings"].tap()
        title("Settings")
    }

    func testSessionMenuActions() {
        let menu = openSessionMenu(many: true)
        let second = menu.buttons.matching(NSPredicate(format: "label CONTAINS 'build-2.example'")).firstMatch
        second.tap()
        let button = app.buttons["Switch sessions"]
        checkSession("dev@build-2.example")
        button.tap()
        scrollToMenuBottom(menu)
        menu.buttons["Rename"].tap()
        let alert = app.alerts["Rename session"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText("Edited")
        alert.buttons["Save"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 4))
        let title = button.value as? String ?? ""
        XCTAssertTrue(title.hasSuffix("Edited"))
        button.tap()
        XCTAssertTrue(menu.buttons.matching(NSPredicate(format: "label CONTAINS 'Edited'")).firstMatch.waitForExistence(timeout: 3))
        scrollToMenuBottom(menu)
        menu.buttons["Close session"].tap()
        tap("Close " + title)
        checkSession("dev@build-3.example")
        button.tap()
        XCTAssertTrue(menu.buttons["Local"].waitForExistence(timeout: 3))
        XCTAssertFalse(menu.buttons.matching(NSPredicate(format: "label CONTAINS 'build-2.example'")).firstMatch.exists)
        menu.buttons["Local"].tap()
        checkSession("Local")
    }

    func testSavedServers() {
        app.terminate()
        app.launchArguments = ["--server-list"]
        app.launch()
        tap("New SSH connection")
        title("New SSH session")
        tap("server.direct")
        title("Sign in")
        XCTAssertEqual(app.textFields["Host or IP address"].value as? String, "dev.example")
        XCTAssertEqual(app.textFields["Username"].value as? String, "developer")
        XCTAssertEqual(app.textFields["22"].value as? String, "2222")
        XCTAssertTrue(app.secureTextFields["Password (optional)"].exists)
        XCTAssertFalse(app.textFields["Host or IP address"].isEnabled)
        tap("Cancel")
        tap("New SSH connection")
        tap("server.tmux")
        title("Resume tmux")
        XCTAssertTrue(app.segmentedControls.buttons["Private key"].isSelected)
        XCTAssertTrue(app.staticTexts["The saved key is unavailable. Choose a key to continue."].exists)
        XCTAssertFalse(app.buttons["Resume"].firstMatch.isEnabled)
        tap("Cancel")

        tap("New SSH connection")
        tap("ssh.allServers")
        title("Saved servers")
        let query = app.searchFields.firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 4))
        query.tap()
        query.typeText("build-mac")
        XCTAssertTrue(app.buttons["server.tailnet"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["server.direct"].exists)
        tap("server.tailnet")
        title("Sign in")
        XCTAssertFalse(app.buttons["Connect"].firstMatch.isEnabled)
        XCTAssertTrue(app.staticTexts["Connect to Tailscale to use this saved server."].exists)
        tap("Cancel")

        func openServers() {
            if app.buttons["sidebar.servers"].exists {
                tap("sidebar.servers")
            } else {
                tap("Switch sessions")
                tap("Saved servers")
            }
            title("Saved servers")
        }
        openServers()
        app.buttons["server.direct"].swipeLeft()
        tap("Forget")
        XCTAssertTrue(app.buttons["server.direct"].waitForNonExistence(timeout: 4))
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["Command palette"].waitForExistence(timeout: 10))
        openServers()
        XCTAssertTrue(app.buttons["server.tailnet"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["server.tmux"].exists)
        XCTAssertFalse(app.buttons["server.direct"].exists)
    }

    func testCodeSnippets() {
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        tap("terminal.snippets")
        title("Code snippets")
        tap("Add snippet")
        title("New snippet")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        let name = app.textFields["Snippet name"]
        name.tap()
        name.typeText("Build project")
        let code = app.textViews["snippet.code"]
        let sample = "if make test; then\n  make build\nfi"
        code.tap()
        code.typeText(sample)
        XCTAssertEqual(code.value as? String, sample)
        XCTAssertFalse(app.buttons["Save and insert"].isEnabled)
        capture("Snippets-editor")
        tap("Save")
        title("Code snippets")
        XCTAssertTrue(app.buttons["Insert Build project"].waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        tap("terminal.snippets")
        title("Code snippets")
        XCTAssertTrue(app.buttons["Insert Build project"].waitForExistence(timeout: 4))
        capture("Snippets-library")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("missing-code")
        XCTAssertTrue(app.buttons["Insert Build project"].waitForNonExistence(timeout: 3))
        // On iPad the sheet moves as the software keyboard comes up. Wait
        // for that transition before tapping the small clear target, then
        // verify the filter actually cleared before typing the next query.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        let clear = search.buttons.firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        clear.tap()
        XCTAssertTrue(app.buttons["Insert Build project"].waitForExistence(timeout: 4))
        search.tap()
        search.typeText("make test\n")
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
        XCTAssertEqual(search.value as? String, "make test")
        tap("Insert Build project")
        XCTAssertTrue(app.alerts["Could not insert snippet"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Copy code"].exists)
        tap("Cancel")
        tap("Options for Build project")
        tap("Edit")
        title("Edit snippet")
        XCTAssertEqual(code.value as? String, sample)
        name.tap()
        name.typeText(" v2")
        tap("Save")
        title("Code snippets")
        tap("Options for Build project v2")
        tap("Unpin")
        tap("Options for Build project v2")
        XCTAssertTrue(app.buttons["Pin to shortcut bar"].waitForExistence(timeout: 3))
        tap("Delete")
        tap("Delete Build project v2")
        XCTAssertTrue(app.buttons["Insert Build project v2"].waitForNonExistence(timeout: 3))

        tap("Add snippet")
        title("New snippet")
        name.tap()
        name.typeText("Check status")
        code.tap()
        code.typeText("git status")
        XCTAssertTrue(app.buttons["Save and insert"].isEnabled)
        if !app.buttons["Save and insert"].isHittable { app.swipeUp() }
        tap("Save and insert")
        XCTAssertTrue(app.navigationBars["Code snippets"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["New snippet"].waitForNonExistence(timeout: 3))
        tap("^C")
        tap("terminal.snippets")
        tap("Insert Check status")
        XCTAssertTrue(app.navigationBars["Code snippets"].waitForNonExistence(timeout: 3))
        tap("^C")
        tap("terminal.snippets")
        tap("Options for Check status")
        tap("Delete")
        tap("Delete Check status")
        tap("Done")
    }

    func testSettingsRows() {
        let interrupt = app.buttons["^C"].firstMatch
        let eof = app.buttons["^D"].firstMatch
        XCTAssertTrue(eof.waitForExistence(timeout: 4))
        XCTAssertTrue(eof.isHittable)
        XCTAssertGreaterThan(eof.frame.minX, interrupt.frame.maxX)
        func save(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if app.buttons["sidebar.settings"].exists { tap("sidebar.settings") }
        else { tap("Switch sessions"); tap("Settings") }
        title("Settings")
        save("Preferences-main")
        let copy = app.switches["Copy on selection"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        let value = copy.value as? String
        let knob = copy.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        knob.tap()
        XCTAssertNotEqual(copy.value as? String, value)
        knob.tap()
        XCTAssertEqual(copy.value as? String, value)
        tap("Font & cursor")
        title("Font & cursor")
        XCTAssertTrue(app.buttons["Reset text size"].waitForExistence(timeout: 3))
        save("Preferences-font")
        app.navigationBars["Font & cursor"].buttons.firstMatch.tap()
        title("Settings")
        let shortcuts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Shortcut bar'")).firstMatch
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 5))
        shortcuts.tap()
        title("Shortcut bar")
        XCTAssertTrue(app.buttons["Manage snippets"].waitForExistence(timeout: 4))
        save("Preferences-keyboard")
        tap("Manage snippets")
        title("Code snippets")
        XCTAssertTrue(app.buttons["Add snippet"].exists)
        app.navigationBars["Code snippets"].buttons.firstMatch.tap()
        title("Shortcut bar")
        app.navigationBars["Shortcut bar"].buttons.firstMatch.tap()
        title("Settings")
        let ssh = app.buttons["SSH & tmux"].firstMatch
        for _ in 0..<3 {
            if ssh.exists && ssh.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(ssh.isHittable)
        save("Preferences-connections")
        ssh.tap()
        title("SSH & tmux")
        XCTAssertTrue(app.steppers.firstMatch.waitForExistence(timeout: 4))
        save("Preferences-ssh")
    }

    func testAutoConnectTailscale() {
        func openSettings() -> XCUIElement {
            if app.buttons["sidebar.settings"].exists {
                tap("sidebar.settings")
            } else {
                tap("Switch sessions")
                tap("Settings")
            }
            title("Settings")
            let toggle = app.switches["settings.autoConnectTailscale"].firstMatch
            // Form creates the connection rows lazily below the first screen.
            for _ in 0..<3 {
                if toggle.exists && toggle.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(toggle.waitForExistence(timeout: 4))
            XCTAssertTrue(toggle.isHittable)
            return toggle
        }
        let toggle = openSettings()
        XCTAssertEqual(toggle.value as? String, "1")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "AutoConnect"
        attachment.lifetime = .keepAlways
        add(attachment)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.terminate()
        app.launch()
        let restored = openSettings()
        XCTAssertEqual(restored.value as? String, "0")
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(restored.value as? String, "1")
        tap("Done")
        XCTAssertEqual(app.buttons["header.tailscale"].value as? String, "Disconnected")
    }

    func testAppIcons() {
        func openGallery() {
            if app.buttons["sidebar.settings"].exists {
                tap("sidebar.settings")
            } else {
                tap("Switch sessions")
                tap("Settings")
            }
            title("Settings")
            tap("settings.appIcon")
            title("App Icon")
        }
        func save(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func change(_ name: String) {
            let button = app.buttons["icon." + name]
            XCTAssertTrue(button.isEnabled)
            button.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let alert = springboard.alerts.firstMatch
            if alert.waitForExistence(timeout: 2), alert.buttons["OK"].exists {
                alert.buttons["OK"].tap()
            } else if app.alerts.firstMatch.exists {
                app.alerts.firstMatch.buttons["OK"].tap()
            }
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
        openGallery()
        for name in ["Kaku", "Frost", "Tide", "Sunset", "Iris", "Classic"] {
            XCTAssertTrue(app.buttons["icon." + name].waitForExistence(timeout: 3))
        }
        XCTAssertTrue(app.buttons["icon.Kaku"].isSelected)
        save("Icons-default")
        for mode in ["Dark", "Clear", "Tinted", "Default"] {
            app.segmentedControls.buttons[mode].tap()
            XCTAssertTrue(app.segmentedControls.buttons[mode].isSelected)
            XCTAssertTrue(app.buttons["icon.Kaku"].isSelected)
            if mode == "Clear" { save("Icons-clear") }
        }
        change("Sunset")
        save("Icons-sunset")
        app.terminate()
        app.launch()
        openGallery()
        XCTAssertTrue(app.buttons["icon.Sunset"].isSelected)
        for name in ["Frost", "Tide", "Iris", "Classic", "Kaku"] {
            change(name)
        }
    }
    #endif

    func testThemes() {
        tap("Themes")
        title("Themes")
        let automatic = app.switches["themes.followSystem"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertEqual(automatic.value as? String, "1")
        let dark = app.buttons["Tokyo Night"].firstMatch
        let light = app.buttons["Tokyo Night Day"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        XCTAssertNotEqual(dark.isSelected, light.isSelected)
        let alternative = dark.isSelected ? light : dark
        alternative.tap()
        XCTAssertEqual(automatic.value as? String, "0")
        XCTAssertTrue(alternative.isSelected)
        app.terminate()
        app.launch()
        tap("Themes")
        title("Themes")
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertEqual(automatic.value as? String, "0")
        XCTAssertTrue(alternative.isSelected)
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(automatic.value as? String, "1")
        XCTAssertFalse(alternative.isSelected)
    }

    // XCUITest attaches a virtual keyboard on the first modifier press.
    // Allow iOS to register the app's commands before the non-modifier key.
    private func shortcut(_ input: String, shift: Bool = false) {
        app.typeKey(.shift, modifierFlags: [])
        app.typeKey(input, modifierFlags: shift ? [.command, .shift] : .command)
    }

    func testHardwareFind() {
        // The repeating cursor animation never becomes idle for XCUITest.
        // Exercise the real settings picker before focusing the terminal.
        shortcut(",")
        title("Settings")
        tap("Font & cursor")
        title("Font & cursor")
        let cursor = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cursor'")).firstMatch
        XCTAssertTrue(cursor.waitForExistence(timeout: 4))
        cursor.tap()
        tap("Steady Block")
        app.navigationBars["Font & cursor"].buttons.firstMatch.tap()
        title("Settings")
        tap("Done")
        tap("Toggle keyboard")
        // A simulator with a software keyboard changes responders during
        // presentation. A paired hardware keyboard may have no keyboard view.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        shortcut("f")
        let field = app.textFields["Find in terminal"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Local")
        tap("Next match")
        tap("Close search")
        shortcut("p", shift: true)
        title("Commands")
    }
}
