import SafariServices
import SnakeKit
import SwiftUI

/// Which browsers' extension may ask Snake.
struct BrowserSettings: View {
    @Environment(AppModel.self) private var model
    @State private var allowed: Set<HostBrowser> = []
    @State private var problem: String?

    static let safari = "com.ariuan.snake.safari"
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    /// Only a build signed by a team has it.
    private static let hasSafari = Bundle.main.builtInPlugInsURL.map {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("SnakeSafari.appex").path)
    } ?? false

    var body: some View {
        Section {
            ForEach(HostBrowser.allCases) { browser in
                Toggle("Allow \(browser.rawValue)", isOn: Binding { allowed.contains(browser) } set: { set(browser, $0) })
            }
            .disabled(model.bundledTool == nil || model.demo)
            if model.bundledTool == nil {
                Text("This copy of the app was built without the command line tool.")
                    .foregroundStyle(.secondary)
            }
            if Self.hasSafari {
                LabeledContent("Safari") {
                    Button("Open Safari's Settings") { openSafari() }
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("Browser Extension")
        } footer: {
            Text("Snake's extension shows how the site you are on goes, adds it to a policy, and pauses Snake. It sees the names of your policies, tunnels and routers and the rule for a site, but no keys or activity. Two switches in the extension, off at first, let it tell Snake what pages load, for Activity. In Safari you turn it on in Safari's own settings.")
        }
        .onAppear { allowed = Set(HostBrowser.allCases.filter { $0.allowed(home: Self.home) }) }
    }

    private func set(_ browser: HostBrowser, _ on: Bool) {
        guard let tool = model.bundledTool else { return }
        problem = nil
        do {
            if on { try browser.allow(tool, home: Self.home) } else { try browser.forbid(home: Self.home) }
            if on { allowed.insert(browser) } else { allowed.remove(browser) }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func openSafari() {
        problem = nil
        SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.safari) { error in
            guard error != nil else { return }
            Task { @MainActor in problem = tr("Safari does not list the extension. Open Safari, then Settings > Extensions.") }
        }
    }
}
