#if canImport(SwiftUI)
import SwiftUI

// The parts of the Activity page about the requests in connections that
// Snake opened, the same on the Mac and the iPhone.

/// The switch at the top of the list. Without it the requests are there without
/// their headers and bodies.
public struct LiveTrafficBar: View {
    private let state: LiveTrafficState
    private let helper: any HelperAPI
    /// Why it cannot be switched on (nil: it can).
    private let unable: String?
    /// The helper can pause and export requests.
    private let again: Bool
    /// It can pause answers too.
    private let answers: Bool
    /// The browser's extension adds its requests.
    private let browser: Bool
    private let tell: (String) -> Void
    @State private var saving = false

    public init(state: LiveTrafficState, helper: any HelperAPI, unable: String?, again: Bool, answers: Bool, browser: Bool, tell: @escaping (String) -> Void) {
        self.state = state
        self.helper = helper
        self.unable = unable
        self.again = again
        self.answers = answers
        self.browser = browser
        self.tell = tell
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switches
            if !state.live.events.isEmpty {
                HStack(spacing: 16) {
                    Button("Clear") { Task { if let why = await state.clear(helper) { tell(why) } } }
                        .accessibilityLabel(tr("Clear the requests"))
                    if again {
                        Button("Save as HAR…") { saving = true }
                            .accessibilityLabel(tr("Save the requests as a HAR file"))
                    }
                }
                .buttonStyle(.borderless)
            }
            if unable == nil, state.isOn {
                if again {
                    PauseControl(state: state, helper: helper, answers: answers, tell: tell)
                } else {
                    Text(RequestActions.older).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .savesHAR($saving, of: saved, helper, failed: tell)
    }

    /// The requests of the HAR file. The iPhone names them, to get them in parts.
    private var saved: [UInt64] {
        #if os(iOS)
        state.live.events.map(\.id)
        #else
        []
        #endif
    }

    private var switches: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Traffic").fontWeight(.medium)
                Text(unable ?? tr("Shows requests with their headers and bodies from now on. These stay on this device until you switch this off or have not looked for 10 minutes, and can hold passwords."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if unable == nil, browser {
                    Text("Your browser's extension adds its own requests, without contents.").font(.caption).foregroundStyle(.secondary)
                }
                if unable == nil, let problem = state.problem {
                    Label(said(problem), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle("Live Traffic", isOn: Binding(get: { state.isOn }, set: { on in Task { if let why = await state.keepContent(on, helper) { tell(why) } } }))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(unable != nil && !state.isOn) // what is kept can always be dropped
        }
    }
}

/// A request in a list: what was asked, and how it went.
public struct RequestLines: View {
    private let exchange: Exchange

    public init(exchange: Exchange) { self.exchange = exchange }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: String(exchange.shownMethod.prefix(16))) // a page can make one up
                    .font(.caption2.weight(.semibold))
                    .fixedSize() // in a narrow list the rest wraps
                    .padding(.horizontal, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                Text(verbatim: exchange.place)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Group {
                if exchange.detail.isEmpty {
                    outcome
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            outcome
                            Text("·").foregroundStyle(.tertiary)
                            Text(exchange.detail).foregroundStyle(.secondary).lineLimit(1)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            outcome
                            Text(exchange.detail).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .font(.caption)
        }
    }

    private var outcome: some View {
        Label(exchange.outcome, systemImage: exchange.symbol)
            .foregroundStyle(exchange.isWaiting ? .orange : exchange.failed ? .red : .secondary)
    }
}

/// All about one request and its answer. `connection` is a section about the
/// connection it came on.
public struct ExchangeForm<Connection: View>: View {
    private let host: any FollowHost
    private var helper: any HelperAPI { host.helper }
    /// The policy that took its connection, if that is known.
    private let policy: Int?
    @State private var exchange: Exchange
    @State private var problem: String?
    /// `exchange` is more than the list's.
    @State private var read = false
    /// Counts what was done with it: then it is read again.
    @State private var turn = 0
    /// Contents are kept: once they are not, the ones shown go too.
    private let kept: Bool
    /// The helper can send requests again.
    private let again: Bool
    private let connection: Connection
    /// It waited when it was opened: what to do with it comes first, and stays there.
    @State private var waited: Bool

    /// Another exchange needs another `id` of the view.
    public init(host: any FollowHost, exchange: Exchange, policy: Int?, kept: Bool, again: Bool, @ViewBuilder connection: () -> Connection) {
        self.host = host
        self.policy = policy
        self.kept = kept
        self.again = again
        _exchange = State(initialValue: exchange)
        _waited = State(initialValue: exchange.isWaiting)
        self.connection = connection()
    }

    private var actions: some View {
        RequestActions(exchange: exchange, helper: helper,
                       unable: !again ? RequestActions.older : kept ? nil : tr("Switch live traffic on to use this request.")) { turn += 1 }
    }

    public var body: some View {
        Form {
            if waited { actions }
            Section("Request") {
                LabeledContent("Address") { Text(verbatim: exchange.address).textSelection(.enabled) }
                LabeledContent("Method", value: exchange.shownMethod)
                if !exchange.app.shownName.isEmpty { LabeledContent("App", value: exchange.app.shownName) }
                LabeledContent("Time") { Text(exchange.time, format: .dateTime.hour().minute().second()) }
                if let browser = exchange.browser {
                    if let page = browser.page { LabeledContent("Page", value: page.escapingControls) }
                    if let kind = browser.kind { LabeledContent("Kind", value: kind.escapingControls) }
                } else {
                    LabeledContent("Sent", value: Exchange.size(exchange.sent))
                }
            }
            Section("Answer") {
                LabeledContent("Status", value: exchange.progress)
                if exchange.browser == nil { LabeledContent("Received", value: Exchange.size(exchange.received)) }
                if let error = exchange.error { LabeledContent("Problem", value: said(error).escapingControls) }
            }
            if exchange.browser == nil {
                if !waited { actions }
                NewRuleSection(host: host, exchange: exchange, policy: policy, kept: kept)
            }
            MatchedRules(exchange: exchange)
            if read, !exchange.missing.isEmpty {
                Section { ForEach(exchange.missing, id: \.self) { Text($0).foregroundStyle(.secondary) } }
            }
            if let changes = exchange.parsed?.changes { ChangesSections(changes: changes) }
            if exchange.browser == nil { ExchangeContents(helper: helper, exchange: exchange, read: read) }
            Complaint(problem.map { said($0) })
            if exchange.browser == nil { connection }
        }
        .formStyle(.grouped)
        .readsExchange($exchange, read: $read, problem: $problem, kept: kept, turn: turn, helper: helper)
    }
}

/// Makes a rule from a request: a section of a form.
struct NewRuleSection: View {
    let host: any FollowHost
    let exchange: Exchange
    let policy: Int?
    let kept: Bool

    var body: some View {
        let known = host.status?.canTryRules ?? true
        Section {
            NewRuleButton(host: host, exchange: exchange, policy: policy, enabled: known && kept)
        } header: {
            Text("Rules")
        } footer: {
            if !known {
                Text("The Snake that runs the policies is older and cannot make rules from requests. Update it first.")
            } else if !kept {
                Text("Switch live traffic on to use this request.")
            }
        }
    }
}

/// The content rules that found something in a request: a section of a form.
struct MatchedRules: View {
    let exchange: Exchange

    var body: some View {
        if !exchange.matches.isEmpty {
            Section("Content Rules") {
                ForEach(Array(exchange.matches.enumerated()), id: \.offset) { _, m in
                    LabeledContent(m.rule, value: m.count == 1 ? tr("1 match") : tr("\(m.count) matches"))
                }
            }
        }
    }
}

extension View {
    /// Reads all of a request while it is shown, until it is over.
    func readsExchange(_ exchange: Binding<Exchange>, read: Binding<Bool>, problem: Binding<String?>, kept: Bool, turn: Int, helper: any HelperAPI) -> some View {
        modifier(ReadsExchange(exchange: exchange, read: read, problem: problem, kept: kept, turn: turn, helper: helper))
    }
}

private struct ReadsExchange: ViewModifier {
    @Binding var exchange: Exchange
    @Binding var read: Bool
    @Binding var problem: String?
    let kept: Bool
    let turn: Int
    let helper: any HelperAPI

    private struct Reading: Equatable {
        var kept: Bool
        var turn: Int
    }

    func body(content: Content) -> some View {
        content
        .task(id: Reading(kept: kept, turn: turn)) {
            // The list has no headers and bodies; and it may not be over.
            var last = exchange.done // the last of an answer is there shortly after its end
            var over = false
            repeat {
                do {
                    exchange = try await helper.exchange(exchange.id)
                    read = true
                    problem = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = error.localizedDescription
                    if !kept { exchange.dropContents() }
                    // These stay open for long: one failure does not end them.
                    guard exchange.webSocket == true || exchange.stream == true else { return }
                }
                (over, last) = (exchange.done && last, exchange.done)
                if !over { try? await Task.sleep(for: .seconds(1)) }
            } while !over && !Task.isCancelled
        }
    }
}

extension LiveTrafficBar {
    /// Why nothing can be seen now (nil: it can). `running`: connections are routed.
    public static func unable(known: Bool, running: Bool) -> String? {
        if !known { return tr("The Snake that runs the policies is older and cannot show requests here. Update it first.") }
        return running ? nil : tr("Requests can be seen while Snake is on.")
    }
}

extension View {
    /// Reads the requests each second while the page is open and `when` holds.
    public func followsLiveTraffic(_ state: LiveTrafficState, _ helper: any HelperAPI, when: Bool) -> some View {
        modifier(FollowsLiveTraffic(state: state, helper: helper, when: when))
    }
}

private struct FollowsLiveTraffic: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let state: LiveTrafficState
    let helper: any HelperAPI
    let when: Bool

    func body(content: Content) -> some View {
        content.task(id: when && phase != .background) {
            guard when, phase != .background else { return }
            while !Task.isCancelled {
                await state.read(helper)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
#endif
