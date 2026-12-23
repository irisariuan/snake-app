import Foundation
import Testing
@testable import SnakeMobile

struct ProblemReportsTests {
    @Test func appAndExtensionShareThem() throws {
        let name = "ProblemReportsTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let reports = ProblemReports(store: store)
        // On until switched off, but silent until the app was allowed.
        #expect(reports.isOn && !reports.isAllowed && !reports.stopTold)
        reports.isOn = false
        reports.isAllowed = true
        #expect(!ProblemReports(store: store).isOn && ProblemReports(store: store).isAllowed)

        reports.writeWords()
        for kinds in ProblemReports.sets { #expect(reports.words(kinds) == ProblemWords(kinds)) }
        #expect(reports.offWords == .off)
        // The app's words win over the extension's own English.
        let german = ["direct": ProblemWords(title: "Direkt", text: "Ohne Tunnel.")]
        store.set(try JSONEncoder().encode(german), forKey: "problemWords")
        #expect(reports.words([.direct]).title == "Direkt")
        #expect(reports.words([.blocked]) == ProblemWords([.blocked]))
    }
}
