import XCTest

/// Real mouse drags in the policy list (demo data: 1 Browsers, folder
/// Work with 2 Work Sites, 3 No Updates on Hotspot, 4 Everything Else).
final class PolicyDragTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = ["SNAKE_DEMO": "1", "SNAKE_PAGE": "policies"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
    }

    private func row(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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
        let from = row(id).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to = row(target).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.05))
        from.press(forDuration: 0.6, thenDragTo: to)
        sleep(2)
    }

    private func picture(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SNAKE_SHOTS"] else { return }
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func testDragsPastFolders() {
        XCTAssertTrue(row("policy-row-1").waitForExistence(timeout: 20))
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
