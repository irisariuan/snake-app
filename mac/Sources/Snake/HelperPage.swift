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
    @State private var toolLinked = false

    private var bundled: URL? { model.bundledHelper }

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Helper", value: model.status == nil ? tr("Not Running") : tr("Running"))
                if let s = model.status {
                    LabeledContent("Version", value: s.version)
                    LabeledContent("Interface", value: s.interface)
                    if model.bundledBuild != nil {
                        LabeledContent("Same as This App's", value: model.helperUpdate ? tr("No") : tr("Yes"))
                    }
                }
                if model.demo {
                    Text("Sample data is shown. No helper is in use.")
                        .foregroundStyle(.secondary)
                }
            }
            if model.helperUpdate {
                Section {
                    Label("The helper that is running is not the one inside this app.", systemImage: "arrow.triangle.2.circlepath")
                    Button("Update Helper…") {
                        run(["install", "-socket-owner", "\(getuid())"])
                    }
                    .disabled(working)
                } header: {
                    Text("Update")
                } footer: {
                    Text("This happens after the app was updated. Updating replaces the installed helper with this app's own and restarts it; connections are interrupted for a moment.")
                }
            }
            Section {
                if bundled == nil {
                    Text("This copy of the app was built without the helper, so it cannot install it.")
                        .foregroundStyle(.secondary)
                }
                Button(model.status == nil ? tr("Install Helper…") : tr("Reinstall Helper…")) {
                    run(["install", "-socket-owner", "\(getuid())"])
                }
                .disabled(bundled == nil || working)
                Button("Remove Helper…", role: .destructive) {
                    run(["uninstall"])
                }
                .disabled(bundled == nil || working)
                if model.config.mitm != nil {
                    Text("Before you remove it, stop trusting its certificate on the HTTPS Interception page.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Install")
            } footer: {
                Text("macOS asks for an administrator password. The helper starts with the Mac and only your account can control it. While it runs, all traffic of this Mac passes through it; connections that no policy covers go out as before.")
            }
            if let proxy = model.systemProxy, !model.demo {
                SystemProxySection(proxy: proxy)
            }
            Section {
                LabeledContent("snake Command", value: toolLinked ? tr("Installed in /usr/local/bin") : tr("Not Installed"))
                if model.bundledTool == nil {
                    Text("This copy of the app was built without the command line tool.")
                        .foregroundStyle(.secondary)
                }
                Button(toolLinked ? tr("Reinstall Command Line Tool…") : tr("Install Command Line Tool…")) {
                    guard let tool = model.bundledTool else { return }
                    runScript(AdminCommand.linkTool(tool.path(percentEncoded: false)))
                }
                .disabled(model.bundledTool == nil || working)
                if toolLinked {
                    Button("Remove Command Line Tool…", role: .destructive) {
                        runScript(AdminCommand.unlinkTool())
                    }
                    .disabled(working)
                }
            } header: {
                Text("Command Line")
            } footer: {
                Text("Puts a link to the app's snake command in /usr/local/bin, so Terminal can control the helper: snake status, snake activity -f, snake help for the rest. Move the app first if you keep it somewhere else: the link points inside it.")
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
        .onAppear(perform: checkTool)
    }

    /// The link exists and points at this app's tool.
    private func checkTool() {
        guard let tool = model.bundledTool,
              let target = try? FileManager.default.destinationOfSymbolicLink(atPath: AdminCommand.toolLink) else {
            toolLinked = false
            return
        }
        toolLinked = URL(fileURLWithPath: target).resolvingSymlinksInPath() == tool.resolvingSymlinksInPath()
    }

    private func runScript(_ script: String) {
        working = true
        complaint = nil
        Task {
            complaint = await Self.osascript(script)
            working = false
            checkTool()
        }
    }

    private func run(_ arguments: [String]) {
        guard let bundled else { return }
        working = true
        complaint = nil
        let script = AdminCommand.appleScript([bundled.path(percentEncoded: false)] + arguments)
        Task {
            complaint = await Self.osascript(script)
            working = false
            // Not told as a helper that stopped by itself.
            if complaint == nil, arguments == ["uninstall"] { ProblemNotifier.shared?.stop() }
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
            return text.isEmpty ? tr("The command failed.") : text
        }.value
    }
}
