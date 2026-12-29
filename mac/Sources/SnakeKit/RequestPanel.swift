#if os(macOS)
import SwiftUI

/// The parts of a request in the Mac's details panel.
public enum RequestPart: Hashable, Sendable { case overview, request, answer, messages }

/// A request in the Mac's details panel: what it is and how it went on top,
/// and below it one part at a time. The iPhone shows the same in one form
/// (ExchangeForm). `connection` is a section about the connection it came on.
public struct RequestPanel<Connection: View>: View {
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
    /// The part that was open stays open for the next request.
    @Binding private var part: RequestPart

    private let close: () -> Void

    /// Another exchange needs another `id` of the view.
    public init(host: any FollowHost, exchange: Exchange, policy: Int?, kept: Bool, again: Bool, part: Binding<RequestPart>, close: @escaping () -> Void, @ViewBuilder connection: () -> Connection) {
        self.host = host
        self.policy = policy
        self.kept = kept
        self.again = again
        _exchange = State(initialValue: exchange)
        _waited = State(initialValue: exchange.isWaiting)
        _part = part
        self.close = close
        self.connection = connection()
    }

    /// Only a WebSocket has messages, and what the browser told has no contents.
    private var shown: RequestPart {
        if exchange.browser != nil { return .overview }
        return part == .messages && exchange.webSocket != true ? .overview : part
    }

    public var body: some View {
        Form {
            switch shown {
            case .overview: overview
            case .request: contents(.request)
            case .answer: contents(.answer)
            case .messages: ExchangeContents(helper: helper, exchange: exchange, read: read, part: .messages)
            }
            Complaint(problem.map { said($0) })
        }
        .formStyle(.grouped)
        .id(shown) // each part from its top
        .safeAreaBar(edge: .top) { header }
        .onAppear { if waited { part = .overview } }
        .readsExchange($exchange, read: $read, problem: $problem, kept: kept, turn: turn, helper: helper)
    }

    private var header: some View {
        PanelHeader(exchange.place, detail: [exchange.shownMethod, exchange.detail].filter { !$0.isEmpty }.joined(separator: " · "), close: close) {
            Image(systemName: exchange.symbol).font(.title2).foregroundStyle(colour).accessibilityHidden(true)
        } below: {
            Text(exchange.progress).fontWeight(.medium).foregroundStyle(colour)
                .padding(.leading, 42) // below the title
            if exchange.browser == nil {
                Picker("Show", selection: Binding(get: { shown }, set: { part = $0 })) {
                    Text("Overview").tag(RequestPart.overview)
                    Text("Request").tag(RequestPart.request)
                    Text("Answer").tag(RequestPart.answer)
                    if exchange.webSocket == true { Text("Messages").tag(RequestPart.messages) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }

    private var colour: AnyShapeStyle {
        exchange.isWaiting ? AnyShapeStyle(.orange) : exchange.failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)
    }

    @ViewBuilder private var overview: some View {
        if waited { actions }
        Section {
            PanelFact(tr("Address"), exchange.address)
            if !exchange.app.shownName.isEmpty { PanelFact(tr("App"), exchange.app.shownName) }
            PanelFact(tr("Time"), exchange.time.formatted(.dateTime.hour().minute().second()))
            if let browser = exchange.browser {
                if let page = browser.page { PanelFact(tr("Page"), page.escapingControls) }
                if let kind = browser.kind { PanelFact(tr("Kind"), kind.escapingControls) }
            } else {
                PanelFact(tr("Sent"), Exchange.size(exchange.sent))
                PanelFact(tr("Received"), Exchange.size(exchange.received))
            }
            if let error = exchange.error { PanelFact(tr("Problem"), said(error).escapingControls, warns: true) }
        }
        missing
        if exchange.browser == nil {
            if !waited { actions }
            NewRuleSection(host: host, exchange: exchange, policy: policy, kept: kept)
        }
        MatchedRules(exchange: exchange)
        if let changes = exchange.parsed?.changes { ChangesSections(changes: changes) }
        if exchange.browser == nil { connection }
    }

    private var actions: some View {
        RequestActions(exchange: exchange, helper: helper,
                       unable: !again ? RequestActions.older : kept ? nil : tr("Switch live traffic on to use this request.")) { turn += 1 }
    }

    @ViewBuilder private var missing: some View {
        if read, !exchange.missing.isEmpty {
            Section { ForEach(exchange.missing, id: \.self) { Text($0).foregroundStyle(.secondary) } }
        }
    }

    @ViewBuilder private func contents(_ part: ExchangeContents.Part) -> some View {
        if exchange.has(part) {
            ExchangeContents(helper: helper, exchange: exchange, read: read, part: part)
        } else if !read {
            if problem == nil { ProgressView().controlSize(.small) }
        } else if !exchange.missing.isEmpty {
            missing
        } else {
            Text(part == .answer && !exchange.done ? tr("Waiting…") : tr("No headers and no body were kept."))
                .foregroundStyle(.secondary)
        }
    }
}

extension Exchange {
    /// There is something to show of its request or its answer.
    func has(_ part: ExchangeContents.Part) -> Bool {
        switch part {
        case .request: !requestHeaders.isEmpty || !(requestBody ?? "").isEmpty || parsed?.requestBody != nil || parsed?.query.isEmpty == false
        case .answer: !answerHeaders.isEmpty || !(answerBody ?? "").isEmpty || parsed?.answerBody != nil
        case .all, .messages: true
        }
    }
}
#endif
