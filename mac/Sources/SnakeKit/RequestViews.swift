#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

// What the person does with a request of the Activity page, the same on the
// Mac and the iPhone: pause it, change it, send it again, take it along.

extension HelperStatus {
    /// It can pause, send again and export requests.
    public var canSendAgain: Bool { knows("mitm_again") }
    /// It can pause what sites answer too.
    public var canPauseAnswers: Bool { knows("mitm_answers") }
}

/// The helper's words, as a sentence.
private func words(_ error: any Error) -> String {
    let said = said(error.localizedDescription)
    return said.prefix(1).uppercased() + said.dropFirst()
}

/// Which requests and answers wait for the person.
struct PauseControl: View {
    let state: LiveTrafficState
    let helper: any HelperAPI
    /// The helper can pause answers.
    let answers: Bool
    let tell: (String) -> Void
    @State private var sites = ""
    @State private var chosen = HoldWhat.requests

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.holding.isEmpty {
                HStack {
                    TextField("Sites to Pause", text: $sites, prompt: Text(tr("example.com, or * for all")))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .asTyped()
                        .onSubmit(pause)
                    Button("Pause", action: pause)
                        .buttonStyle(.borderless)
                        .disabled(LiveTrafficState.sites(sites).isEmpty)
                }
                Picker("What to Pause", selection: $chosen) {
                    ForEach(HoldWhat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!answers)
                Text(answers ? starts : tr("The Snake that runs the policies is older and can pause only requests. Update it to pause answers too."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Label(state.waitingText(shownSites), systemImage: "pause.circle")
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

    private var what: HoldWhat { answers ? chosen : .requests }

    private var starts: String {
        switch what {
        case .answers: tr("What these sites answer waits until you pass it on, change it or stop it.")
        case .both: tr("New requests to these sites, and then their answers, wait until you let them go, change them or stop them.")
        default: tr("New requests to these sites wait until you send, change or stop them.")
        }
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
        Task { if let why = await state.hold(list, what, helper) { tell(why) } }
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
    @State private var answer: EditedAnswer?
    @State private var saving = false
    @State private var note: String?
    @State private var problem: String?
    /// What the person let go or stopped, and the list does not show yet: a
    /// request, and then maybe its answer.
    @State private var decided: HoldWhat?

    private var waits: HoldWhat? {
        let what = exchange.answerWaits ? HoldWhat.answers : exchange.isWaiting ? .requests : nil
        return what == decided ? nil : what
    }

    var body: some View {
        Section {
            Group {
                if waits == .answers {
                    Button("Pass On As It Is", systemImage: "play") { decide(stop: false) }
                    Button("Change and Pass On…", systemImage: "square.and.pencil", action: editAnswer)
                    Button("Stop It", systemImage: "xmark.circle", role: .destructive) { decide(stop: true) }
                } else if waits != nil {
                    Button("Send As It Is", systemImage: "play") { decide(stop: false) }
                    Button("Change and Send…", systemImage: "square.and.pencil") { edit(held: true) }
                    Button("Stop It", systemImage: "xmark.circle", role: .destructive) { decide(stop: true) }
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
                    RequestEditor(helper: helper, draft: e.draft, held: e.held) { draft in
                        if e.held {
                            _ = try await helper.letGo(exchange.id, HeldAnswer(draft: draft))
                            decided = .requests
                        } else {
                            try await helper.sendAgain(draft)
                            note = tr("It was sent. The answer is at the top of the list.")
                        }
                        done()
                    }
                }
            Button("Save as HAR…", systemImage: "square.and.arrow.down") { saving = true }
                .disabled(unable != nil)
                .sheet(item: $answer) { a in
                    AnswerEditor(helper: helper, draft: a.draft) { typed in
                        _ = try await helper.passOn(exchange.id, HeldReply(answer: typed))
                        decided = .answers
                        done()
                    }
                }
                .savesHAR($saving, of: [exchange.id], helper) { problem = $0 }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text(waits == .answers ? tr("This Answer Waits for You") : waits != nil ? tr("This Request Waits for You") : tr("Use This Request"))
        } footer: {
            if let unable { Text(unable) }
        }
    }

    private func decide(stop: Bool) {
        let (what, before) = (waits, decided)
        decided = what
        problem = nil
        Task {
            do {
                if what == .answers {
                    _ = try await helper.passOn(exchange.id, HeldReply(stop: stop ? true : nil))
                } else {
                    _ = try await helper.letGo(exchange.id, stop ? .stop : .go)
                }
                done()
            } catch {
                if decided == what { decided = before }
                problem = words(error)
            }
        }
    }

    private func editAnswer() {
        problem = nil
        Task {
            do { answer = EditedAnswer(draft: try await helper.answerDraft(exchange.id)) } catch { problem = words(error) }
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

private struct EditedAnswer: Identifiable {
    let id = UUID()
    let draft: AnswerDraft
}

/// The answer of a site, to be changed and passed on to the app.
struct AnswerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AnswerDraft
    @State private var status: String
    @State private var headers: String
    @State private var complaint: String?
    @State private var sending = false
    private let helper: any HelperAPI
    private var bodyType: CodeType {
        CodeType(helper: helper, type: CodeColours.type(headers: RequestDraft.lines(headers), format: draft.bodyFormat))
    }
    private let send: (AnswerDraft) async throws -> Void

    init(helper: any HelperAPI, draft: AnswerDraft, send: @escaping (AnswerDraft) async throws -> Void) {
        self.helper = helper
        _draft = State(initialValue: draft)
        _status = State(initialValue: String(draft.status))
        _headers = State(initialValue: draft.headers.joined(separator: "\n"))
        self.send = send
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Status", text: $status)
                        .asTyped()
                } footer: {
                    Text("The app gets what is written here, not what the site sent.")
                }
                Section {
                    PlainEditor(text: $headers, label: tr("Headers"))
                        .frame(height: 130)
                } header: {
                    Text("Headers")
                } footer: {
                    Text("One per line, as Name: value. Snake adds the length of the body.")
                }
                Section {
                    if !draft.isBodyFixed {
                        PlainEditor(text: $draft.body, label: tr("Body"), code: bodyType)
                            .frame(height: 200)
                    }
                } header: {
                    Text("Body")
                } footer: {
                    if let note = draft.bodyNote { Text(note) }
                }
                Complaint(complaint)
            }
            .navigationTitle("Change Answer")
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pass On") { sendTyped() }.disabled(sending || typedStatus == nil)
                }
            }
        }
    }

    private var typedStatus: Int? { Int(status.trimmingCharacters(in: .whitespaces)) }

    private func sendTyped() {
        var typed = draft
        typed.status = typedStatus ?? draft.status
        typed.headers = RequestDraft.lines(headers)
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

/// A request to be changed and sent.
struct RequestEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RequestDraft
    @State private var headers: String
    @State private var complaint: String?
    @State private var sending = false
    private let helper: any HelperAPI
    private var bodyType: CodeType {
        CodeType(helper: helper, type: CodeColours.type(headers: RequestDraft.lines(headers), format: draft.bodyFormat))
    }
    private let held: Bool
    private let send: (RequestDraft) async throws -> Void

    init(helper: any HelperAPI, draft: RequestDraft, held: Bool, send: @escaping (RequestDraft) async throws -> Void) {
        self.helper = helper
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
                        PlainEditor(text: $draft.body, label: tr("Body"), code: bodyType)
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
