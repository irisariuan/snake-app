import Foundation
import SnakeKit
import SwiftUI

/// Installing and removing the routing helper.
///
/// The helper must run as root: the virtual interface it captures
/// traffic with can only be opened by root. Without a paid Apple
/// developer account the app cannot use Apple's own helper
/// registration, so the bundled helper installs itself as a launch
/// daemon when it is run once with administrator rights.
struct HelperPage: View {
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var complaint: String?

    private var bundled: URL? { Bundle.main.url(forResource: "snaked", withExtension: nil) }

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Helper", value: model.status == nil ? "Not Running" : "Running")
                if let s = model.status {
                    LabeledContent("Version", value: s.version)
                    LabeledContent("Interface", value: s.interface)
                }
                if model.demo {
                    Text("Sample data is shown. No helper is in use.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                if bundled == nil {
                    Text("This copy of the app was built without the helper, so it cannot install it.")
                        .foregroundStyle(.secondary)
                }
                Button(model.status == nil ? "Install Helper…" : "Reinstall Helper…") {
                    run(["install", "-socket-owner", "\(getuid())"])
                }
                .disabled(bundled == nil || working)
                Button("Remove Helper…", role: .destructive) {
                    run(["uninstall"])
                }
                .disabled(bundled == nil || working)
            } header: {
                Text("Install")
            } footer: {
                Text("macOS asks for an administrator password. The helper starts with the Mac and only your account can control it. While it runs, all traffic of this Mac passes through it; connections that no policy covers go out as before.")
            }
            if let complaint {
                Section {
                    Label(complaint, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Helper")
    }

    private func run(_ arguments: [String]) {
        guard let bundled else { return }
        working = true
        complaint = nil
        let script = AdminCommand.appleScript([bundled.path(percentEncoded: false)] + arguments)
        Task {
            complaint = await Self.osascript(script)
            working = false
            await model.refresh()
        }
    }

    /// Runs one AppleScript line; returns what went wrong, or nil.
    private static func osascript(_ script: String) async -> String? {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = Pipe()
            do {
                try p.run()
            } catch {
                return error.localizedDescription
            }
            let said = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus == 0 { return nil }
            let text = String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "The command failed." : text
        }.value
    }
}
