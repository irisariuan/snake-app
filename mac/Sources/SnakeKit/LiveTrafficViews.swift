#if canImport(SwiftUI)
import SwiftUI

// The parts of the Activity page about the requests in connections that
// Snake opened, the same on the Mac and the iPhone.

/// The switch at the top of the list. Without it only what a content rule
/// recorded is there.
public struct LiveTrafficBar: View {
    private let state: LiveTrafficState
    private let helper: any HelperAPI
    /// Why it cannot be switched on (nil: it can).
    private let unable: String?
    private let tell: (String) -> Void

    public init(state: LiveTrafficState, helper: any HelperAPI, unable: String?, tell: @escaping (String) -> Void) {
        self.state = state
        self.helper = helper
        self.unable = unable
        self.tell = tell
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Traffic").fontWeight(.medium)
                Text(unable ?? tr("Shows the requests in connections that Snake opens from now on, with their contents, while this page is open. They stay on this device until you switch this off, and can hold passwords."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if unable == nil, let problem = state.problem {
                    Label(said(problem), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !state.live.events.isEmpty {
                Button("Clear") { Task { if let why = await state.clear(helper) { tell(why) } } }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(tr("Clear the requests"))
            }
            Toggle("Live Traffic", isOn: Binding(get: { state.isOn }, set: { on in Task { if let why = await state.keepContent(on, helper) { tell(why) } } }))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(unable != nil && !state.isOn) // what is kept can always be dropped
        }
        .padding(.vertical, 4)
    }
}

/// A request in a list: what was asked, and how it went.
public struct RequestLines: View {
    private let exchange: Exchange

    public init(exchange: Exchange) { self.exchange = exchange }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: exchange.shownMethod)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                Text(verbatim: exchange.place)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(exchange.outcome, systemImage: exchange.symbol)
                    .foregroundStyle(exchange.failed ? .red : .secondary)
                if !exchange.detail.isEmpty {
                    Text("·").foregroundStyle(.tertiary)
                    Text(exchange.detail).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
    }
}

/// All about one request and its answer. `connection` is a section about the
/// connection it came on.
public struct ExchangeForm<Connection: View>: View {
    private let helper: any HelperAPI
    @State private var exchange: Exchange
    @State private var problem: String?
    /// `exchange` is more than the list's.
    @State private var read = false
    /// Contents are kept: once they are not, the ones shown go too.
    private let kept: Bool
    private let connection: Connection

    /// Another exchange needs another `id` of the view.
    public init(helper: any HelperAPI, exchange: Exchange, kept: Bool, @ViewBuilder connection: () -> Connection) {
        self.helper = helper
        self.kept = kept
        _exchange = State(initialValue: exchange)
        self.connection = connection()
    }

    public var body: some View {
        Form {
            Section("Request") {
                LabeledContent("Address") { Text(verbatim: exchange.address).textSelection(.enabled) }
                LabeledContent("Method", value: exchange.shownMethod)
                if !exchange.app.shownName.isEmpty { LabeledContent("App", value: exchange.app.shownName) }
                LabeledContent("Time") { Text(exchange.time, format: .dateTime.hour().minute().second()) }
                LabeledContent("Sent", value: Exchange.size(exchange.sent))
            }
            Section("Answer") {
                LabeledContent("Status", value: exchange.outcome)
                LabeledContent("Received", value: Exchange.size(exchange.received))
                if let error = exchange.error { LabeledContent("Problem", value: said(error).escapingControls) }
            }
            if !exchange.matches.isEmpty {
                Section("Content Rules") {
                    ForEach(Array(exchange.matches.enumerated()), id: \.offset) { _, m in
                        LabeledContent(m.rule, value: m.count == 1 ? tr("1 match") : tr("\(m.count) matches"))
                    }
                }
            }
            if read, !exchange.missing.isEmpty {
                Section { ForEach(exchange.missing, id: \.self) { Text($0).foregroundStyle(.secondary) } }
            }
            ExchangeContents(helper: helper, exchange: exchange, read: read)
            Complaint(problem.map { said($0) })
            connection
        }
        .formStyle(.grouped)
        .task(id: kept) {
            // The list has no headers and bodies; and it may not be over.
            repeat {
                do {
                    exchange = try await helper.exchange(exchange.id)
                    read = true
                    problem = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = error.localizedDescription
                    if !kept { exchange.dropContents() }
                    // A WebSocket stays open for long: one failure does not end it.
                    guard exchange.webSocket == true else { return }
                }
                if !exchange.done { try? await Task.sleep(for: .seconds(1)) }
            } while !exchange.done && !Task.isCancelled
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
