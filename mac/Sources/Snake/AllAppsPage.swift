import SwiftUI
import SnakeKit

/// Settings for every app: the global settings that folders and
/// policies inherit, and encrypted DNS.
struct AllAppsPage: View {
    @Environment(AppModel.self) private var model
    @State private var global = false
    @State private var encryptedDNS = false
    @State private var shownForTest = false

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else {
                List {
                    row("Global Settings",
                        "Tunnels, kill switch and leak protection that folders and policies inherit.") { global = true }
                    row("Encrypted DNS", EncryptedDNS.summary(model.config)) { encryptedDNS = true }
                }
            }
        }
        .navigationTitle("All Apps")
        .sheet(isPresented: $global) { SettingsEditor(folder: nil) }
        .sheet(isPresented: $encryptedDNS) { EncryptedDNSSheet() }
        .onChange(of: model.status == nil, initial: true) {
            // SNAKE_TEST_EDIT=global or =dns opens that sheet (for pictures).
            guard model.status != nil, !shownForTest else { return }
            switch ProcessInfo.processInfo.environment["SNAKE_TEST_EDIT"] {
            case "global": shownForTest = true; global = true
            case "dns": shownForTest = true; encryptedDNS = true
            default: break
            }
        }
    }

    private func row(_ title: String, _ detail: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            LabeledContent {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            } label: {
                Text(title)
                Text(detail)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
