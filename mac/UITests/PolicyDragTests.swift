import XCTest

/// Real mouse drags in the policy list (demo data: 1 Browsers, folder
/// Work with 2 Work Sites, 3 No Updates on Hotspot, 4 Everything Else).
final class PolicyDragTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Sample data only; the closed-folder setting comes from the
        // arguments, not from the Mac's saved settings.
        app.launchArguments = ["-closedFolders", ""]
        app.launchEnvironment = ["SNAKE_DEMO": "1", "SNAKE_PAGE": "policies", "SNAKE_TEST_MOVES": "/tmp/snake-moves.log"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
    }

    /// The list row (OutlineRow) holding the element with this
    /// identifier: the identifier sits on the row's texts and switch, and
    /// a drag has to start on the row itself.
    private func row(_ id: String) -> XCUIElement {
        app.outlineRows.containing(.any, identifier: id).firstMatch
    }

    /// The rows from top to bottom, by where they are on screen.
    private func order() -> [String] {
        let ids = ["policy-row-1", "folder-row-Work", "policy-row-2", "policy-row-3", "policy-row-4"]
        let shown = ids.filter { row($0).exists }
        let order = shown.sorted { row($0).frame.minY < row($1).frame.minY }
        print("ROW ORDER: " + order.joined(separator: " "))
        return order
    }

    /// Drags `id` onto the top edge of `target` (the gap above it).
    private func drag(_ id: String, above target: String) {
        // The middle of the row is empty space (name on the left, switch
        // on the right).
        let from = row(id).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = row(target).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        // Slowly, and a pause over the gap: a table takes the drop only
        // once the pointer has rested there.
        from.press(forDuration: 0.8, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 1)
        sleep(2)
    }

    /// A picture kept in the result bundle (CI exports it into shots/).
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDragsPastFolders() {
        XCTAssertTrue(row("policy-row-1").waitForExistence(timeout: 20))
        // What the list is made of, for the log (table, outline, cells).
        print("UI TREE BEGIN\n" + app.windows.firstMatch.debugDescription + "\nUI TREE END")
        XCTAssertEqual(order(), ["policy-row-1", "folder-row-Work", "policy-row-2", "policy-row-3", "policy-row-4"])
        picture("drag-0-start")

        // The person's case: policy 1 below the folder, not into it.
        drag("policy-row-1", above: "policy-row-3")
        picture("drag-1-policy-past-folder")
        XCTAssertEqual(order(), ["folder-row-Work", "policy-row-2", "policy-row-1", "policy-row-3", "policy-row-4"])

        // The whole folder, by its header, to below policy 3.
        drag("folder-row-Work", above: "policy-row-4")
        picture("drag-2-folder-moved")
        XCTAssertEqual(order(), ["policy-row-1", "policy-row-3", "folder-row-Work", "policy-row-2", "policy-row-4"])

        // A policy into the folder, in front of its first policy.
        drag("policy-row-1", above: "policy-row-2")
        picture("drag-3-into-folder")
        XCTAssertEqual(order(), ["policy-row-3", "folder-row-Work", "policy-row-1", "policy-row-2", "policy-row-4"])
    }
}
