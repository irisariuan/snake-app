#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

// What the person does with a request of the Activity page, the same on the
// Mac and the iPhone: pause it, change it, send it again, take it along.

extension HelperStatus {
    /// It can pause, send again and export requests.
    public var canSendAgain: Bool { knows("mitm_again") }
}

/// The helper's words, as a sentence.
private func words(_ error: any Error) -> String {
    let said = said(error.localizedDescription)
    return said.prefix(1).uppercased() + said.dropFirst()
}

/// Which requests wait for the person.
struct PauseControl: View {
    let state: LiveTrafficState
    let helper: any HelperAPI
    let tell: (String) -> Void
    @State private var sites = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.holding.isEmpty {
                HStack {
                    TextField("Sites to Pause", text: $sites, prompt: Text(tr("example.com, or * for all")))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .asTyped()
                        .onSubmit(pause)
                    Button("Pause Requests", action: pause)
                        .buttonStyle(.borderless)
                        .disabled(LiveTrafficState.sites(sites).isEmpty)
                }
                Text("New requests to these sites wait until you send, change or stop them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Label(state.waiting == 0 ? tr("Requests to \(shownSites) are paused.") : state.waiting == 1 ? tr("1 request waits for you.") : tr("\(state.waiting) requests wait for you."),
                          systemImage: "pause.circle")
                        .foregroundStyle(state.waiting == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    Spacer(minLength: 0)
                    Button("Stop Pausing") { set([]) }
                        .buttonStyle(.borderless)
                }
                Text(ends)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var ends: String {
        #if os(iOS)
        tr("They go on by themselves after 5 minutes, or 2 minutes after you leave this page. So you can use the app that makes them.")
        #else
        tr("They go on by themselves after 5 minutes, or soon after you leave this page.")
        #endif
    }

    private var shownSites: String { state.holding == ["*"] ? tr("all sites") : state.holding.joined(separator: ", ") }

    private func pause() {
        let list = LiveTrafficState.sites(sites)
        if !list.isEmpty { set(list) }
    }

    private func set(_ list: [String]) {
        Task { if let why = await state.hold(list, helper) { tell(why) } }
    }
}

/// What can be done with one request.
struct RequestActions: View {
    let exchange: Exchange
    let helper: any HelperAPI
    /// Why nothing can be done (nil: it can).
    let unable: String?
    /// Something was done: how it goes on has to be read.
    let done: () -> Void
    static var older: String { tr("The Snake that runs the policies is older and cannot pause, send again or export requests. Update it first.") }

    @State private var editing: EditedRequest?
    @State private var saving = false
    @State private var note: String?
    @State private var problem: String?
    /// The answer that was given and that the list does not show yet.
    @State private var answered = false

    var body: some View {
        Section {
            Group {
                if exchange.isWaiting && !answered {
                    Button("Send As It Is", systemImage: "play") { answer(.go) }
                    Button("Change and Send…", systemImage: "square.and.pencil") { edit(held: true) }
                    Button("Stop It", systemImage: "xmark.circle", role: .destructive) { answer(.stop) }
                } else if exchange.webSocket != true { // it would go as a plain request
                    Button("Send Again…", systemImage: "arrow.clockwise") { edit(held: false) }
                }
            }
            .disabled(unable != nil)
            // On one row that is always there: on the section, every row
            // would open its own. And outside of what is disabled: what is
            // open would be too.
            Button("Copy as cURL", systemImage: "doc.on.doc", action: copy)
                .disabled(unable != nil)
                .sheet(item: $editing) { e in
                    RequestEditor(draft: e.draft, held: e.held) { draft in
                        if e.held {
                            _ = try await helper.letGo(exchange.id, HeldAnswer(draft: draft))
                            answered = true
                        } else {
                            try await helper.sendAgain(draft)
                            note = tr("It was sent. The answer is at the top of the list.")
                        }
                        done()
                    }
                }
            Button("Save as HAR…", systemImage: "square.and.arrow.down") { saving = true }
                .disabled(unable != nil)
                .savesHAR($saving, of: [exchange.id], helper) { problem = $0 }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text(exchange.isWaiting && !answered ? tr("This Request Waits for You") : tr("Use This Request"))
        } footer: {
            if let unable { Text(unable) }
        }
    }

    private func answer(_ a: HeldAnswer) {
        answered = true
        problem = nil
        Task {
            do {
                _ = try await helper.letGo(exchange.id, a)
                done()
            } catch {
                answered = false
                problem = words(error)
            }
        }
    }

    private func edit(held: Bool) {
        problem = nil
        Task {
            do { editing = EditedRequest(draft: try await helper.requestDraft(exchange.id), held: held) } catch { problem = words(error) }
        }
    }

    private func copy() {
        problem = nil
        Task {
            do {
                let c = try await helper.curl(exchange.id)
                copyHere(c.text)
                note = c.loses == true ? tr("Copied, but the command does not hold all of the request. It can hold passwords and what keeps you logged in.")
                    : tr("Copied. The command can hold passwords and what keeps you logged in.")
            } catch { problem = words(error) }
        }
    }
}

private struct EditedRequest: Identifiable {
    let id = UUID()
    let draft: RequestDraft
    let held: Bool
}

/// A request to be changed and sent.
struct RequestEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RequestDraft
    @State private var headers: String
    @State private var complaint: String?
    @State private var sending = false
    private let held: Bool
    private let send: (RequestDraft) async throws -> Void

    init(draft: RequestDraft, held: Bool, send: @escaping (RequestDraft) async throws -> Void) {
        _draft = State(initialValue: draft)
        _headers = State(initialValue: draft.headerText)
        self.held = held
        self.send = send
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Method", text: $draft.method)
                        .asTyped()
                    TextField("Address", text: $draft.url, axis: .vertical)
                        .font(.body.monospaced())
                        .asTyped()
                } footer: {
                    Text(held ? tr("A paused request can only go to the site it was made for.")
                        : tr("It goes the way that this app’s own requests go now, by your policies. Content rules do not change it."))
                }
                Section {
                    PlainEditor(text: $headers, label: tr("Headers"))
                        .frame(height: 130)
                } header: {
                    Text("Headers")
                } footer: {
                    Text("One per line, as Name: value. Snake adds the site and the length of the body.")
                }
                Section {
                    if !draft.isBodyFixed {
                        PlainEditor(text: $draft.body, label: tr("Body"))
                            .frame(height: 130)
                    }
                } header: {
                    Text("Body")
                } footer: {
                    if let note = draft.bodyNote { Text(note) }
                }
                Complaint(complaint)
            }
            .navigationTitle(held ? tr("Change Request") : tr("Send Again"))
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { sendTyped() }.disabled(sending || draft.url.isEmpty || draft.method.isEmpty)
                }
            }
        }
    }

    private func sendTyped() {
        var typed = draft
        typed.headerText = headers
        sending = true
        complaint = nil
        Task {
            defer { sending = false }
            do {
                try await send(typed)
                dismiss()
            } catch { complaint = words(error) }
        }
    }
}

/// A HAR file, as the system saves it.
private struct HARFile: FileDocument {
    static let readableContentTypes: [UTType] = [har]
    static let har = UTType(filenameExtension: "har", conformingTo: .json) ?? .json
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension View {
    /// Asks what may be in the file, and then where it goes. No ids: all requests.
    func savesHAR(_ asking: Binding<Bool>, of ids: [UInt64], _ helper: any HelperAPI, failed: @escaping (String) -> Void) -> some View {
        modifier(SavesHAR(asking: asking, ids: ids, helper: helper, failed: failed))
    }
}

private struct SavesHAR: ViewModifier {
    @Binding var asking: Bool
    let ids: [UInt64]
    let helper: any HelperAPI
    let failed: (String) -> Void
    @State private var file: HARFile?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Save as a HAR file?", isPresented: $asking, titleVisibility: .visible) {
                Button("Save Without Logins") { make(logins: false) }
                Button("Save With Cookies and Logins") { make(logins: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Browsers and other tools can open the file. Without logins, Snake leaves out cookies, login headers and what looks like a login in addresses. Bodies stay as they are, and can hold passwords.")
            }
            .fileExporter(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }), document: file, contentType: HARFile.har, defaultFilename: "Snake.har") { result in
                if case .failure(let error) = result { failed(tr("The file was not saved: \(error.localizedDescription)")) }
            }
    }

    private func make(logins: Bool) {
        Task {
            do { file = HARFile(data: try await helper.har(ids, logins: logins)) } catch { failed(error.localizedDescription) }
        }
    }
}
#endif
