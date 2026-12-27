import SnakeMobile
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var detail: ActivityItem?
    @State private var traffic = LiveTrafficState()
    @State private var interception = InterceptionState()
    @State private var pages = BrowserPagesState()
    @State private var showingPages = false
    @AppStorage("activityShowsLookups") private var showsLookups = true

    /// Newest first. A row keeps its name as new records come in, so the
    /// list and an open detail stay with theirs (as on the Mac).
    private var rows: [ActivityRow] {
        let needle = search.lowercased()
        return ActivityRow.rows(for: model.records).filter { row in
            let r = row.record
            if r.isLookup && !showsLookups { return false }
            if needle.isEmpty { return true }
            let hay = [r.isLookup ? "dns lookup" : "", r.app.shownName, r.app.path ?? "", r.name ?? "", r.shownReverseName ?? "", r.dst, r.verdict.policyName ?? "", r.via].joined(separator: " ").lowercased()
            return hay.contains(needle)
        }
    }

    /// Requests are only this device's own.
    private var requests: [Exchange] { model.computer == nil ? traffic.live.events : [] }
    private var showsTraffic: Bool { model.computer == nil && (model.config.intercepts.isOn || !requests.isEmpty || followsPages && pages.full) }
    private var unable: String? {
        LiveTrafficBar.unable(known: model.status?.knows("mitm_activity") ?? true, running: model.routing)
    }

    /// The sites that are left alone are only this device's own too.
    private var followsInterception: Bool { model.computer == nil && model.config.intercepts.isOn && model.status?.knows("mitm") == true }

    /// What the browser told of its pages is only this device's own too.
    private var followsPages: Bool { model.computer == nil && model.status?.knows("browser_pages") == true && model.routing }
    private var showsPages: Bool { followsPages && !pages.list.pages.isEmpty }
    /// Something stands above the list.
    private var hasTop: Bool { showsTraffic || followsInterception || showsPages }

    private var again: Bool { model.status?.canSendAgain ?? true }

    private var items: [ActivityItem] {
        let needle = search.lowercased()
        return ActivityItem.list(rows, requests.filter { ActivityItem.found($0, needle) })
    }

    var body: some View {
        // Not a Group: an open sheet would go when what it shows changes.
        ZStack {
            if !model.ready {
                CoreMissing()
            } else {
                let items = items
                List {
                    if showsTraffic {
                        LiveTrafficBar(state: traffic, helper: model.helper, unable: unable, again: again, answers: model.status?.canPauseAnswers ?? true, browser: followsPages && pages.full) { model.alert = $0.sentence }
                    }
                    if showsPages {
                        BrowserPagesRow(state: pages) { showingPages = true }
                    }
                    if followsInterception {
                        LeftAloneGroup(state: interception) {
                            Task { if let why = await interception.askAgain(model.helper) { model.alert = why.sentence } }
                        }
                    }
                    // Below what stands above the list: over it, the words covered it.
                    if items.isEmpty, hasTop {
                        nothing
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(items) { item in
                        ZStack {
                            switch item {
                            case .connection(let row): line(row)
                            case .request(let e): line(e)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { detail = item }
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .overlay {
                    if items.isEmpty, !hasTop { nothing }
                }
                // Switching live traffic on adds lines above the list.
                .animation(.default, value: traffic.isOn)
            }
        }
        .sheet(item: $detail) { item in
            switch item {
            case .connection(let row):
                DetailSheet { RecordForm(record: row.record, went: went(row.record), using: $0) { requests(on: row.record) } }
            case .request(let e):
                DetailSheet(large: e.webSocket == true) { using in form(e) { connection(of: e, using: using) } }
            }
        }
        .sheet(isPresented: $showingPages) { PagesSheet(pages: pages) }
        .followsBrowserPages(pages, model.helper, when: followsPages)
        .followsInterception(interception, model.helper, here: false, when: followsInterception)
        .followsLiveTraffic(traffic, model.helper, when: showsTraffic && unable == nil && model.status != nil)
        .onDisappear { traffic.forget() }
        .task {
            // For the automatic pictures.
            if model.demo, let e = await traffic.openForTest(model.helper) { detail = .request(e) }
        }
        .navigationTitle(model.title(tr("Activity")))
        .reads(.activity, of: model)
        .searchable(text: $search, prompt: "Site, address, policy or DNS")
        .toolbar {
            ToolbarItem {
                Toggle("Show DNS Lookups", systemImage: "text.magnifyingglass", isOn: $showsLookups)
            }
        }
    }

    /// Why the list is empty.
    @ViewBuilder private var nothing: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if let problem = model.activityProblem {
            ContentUnavailableView(tr("Activity"), systemImage: "exclamationmark.triangle", description: Text(problem))
        } else if model.recordsRead {
            ContentUnavailableView(
                "No Connections Yet",
                systemImage: "list.bullet.rectangle",
                description: Text(model.routing ? tr("New connections from \(model.here) appear here.")
                                                : tr("Switch Snake on to see where connections go.")))
        }
    }

    private func form(_ e: Exchange, @ViewBuilder connection: () -> some View) -> some View {
        ExchangeForm(host: model, exchange: e, policy: e.conn.flatMap { conn in model.records.last { $0.conn == conn }?.verdict.policy },
                     kept: traffic.live.content, again: again, connection: connection)
            .navigationTitle(e.shownHost)
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func requests(on r: FlowRecord) -> some View {
        let on = ActivityItem.requests(on: r, in: requests)
        if !on.isEmpty {
            Section("Requests") {
                ForEach(on) { e in
                    NavigationLink { form(e) { EmptyView() } } label: { RequestLines(exchange: e) }
                }
            }
        }
    }

    private func connection(of e: Exchange, using: Binding<RuleUse?>) -> some View {
        Section("Connection") {
            if let r = ActivityItem.row(of: e, in: ActivityRow.rows(for: model.records))?.record {
                LabeledContent("Went", value: went(r))
                LabeledContent("Policy", value: r.verdict.policyName ?? tr("None"))
                NavigationLink("Show the Connection") { RecordForm(record: r, went: went(r), using: using) { EmptyView() } }
            } else {
                Text("It is no longer in the list.").foregroundStyle(.secondary)
            }
        }
    }

    private func line(_ row: ActivityRow) -> some View {
        let r = row.record
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                if r.isLookup {
                    Text("DNS")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 4)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                }
                Text(r.name ?? r.dst)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(r.time, format: .dateTime.hour().minute().second())
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Label(went(r), systemImage: symbol(r))
                    .foregroundStyle(failed(r) ? .red : .secondary)
                // How long the answer took: orange from one second.
                if let took = r.tookText {
                    Text("·").foregroundStyle(.tertiary)
                    Text(took)
                        .monospacedDigit()
                        .foregroundStyle((r.tookMs ?? 0) >= 1000 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
            .font(.caption)
            if let answers = r.answers, !answers.isEmpty {
                Text("→ " + answers.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Text(app(r) + (r.isLookup ? tr("asked of ") : "") + "\(r.network.uppercased()) \(r.dst)" + (r.verdict.policyName.map { tr(", policy \($0)") } ?? tr(", no policy")))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ e: Exchange) -> some View {
        HStack(alignment: .firstTextBaseline) {
            RequestLines(exchange: e)
            Spacer()
            Text(e.time, format: .dateTime.hour().minute().second())
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    /// The app, on a computer: iOS does not tell this device's.
    private func app(_ r: FlowRecord) -> String {
        model.computer == nil || r.app.shownName.isEmpty ? "" : r.app.shownName + " · "
    }

    private func failed(_ r: FlowRecord) -> Bool { r.error?.isEmpty == false }

    private func went(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return tr("Failed: \(said(error))") }
        // Apps try several addresses at once and drop the slower tries
        // (Happy Eyeballs, RFC 8305): not a failure.
        if r.isAbandoned { return tr("Not Used: the App Connected Another Way") }
        if r.isLookup {
            switch r.via {
            case "direct":
                // At home the router resolves for a policy it carries;
                // for a blocked app the connection is what gets refused.
                switch r.verdict.action {
                case "router":
                    // The lookup goes out as usual; the router carries the
                    // app's connections through its policy's tunnel.
                    let carrier = r.verdict.routerPolicy.map { tr("the Router’s “\($0)”") } ?? tr("the Router")
                    return tr("Asked Directly · App Protected by \(carrier)")
                case "block": return tr("Asked Directly, Connections Blocked")
                default: return tr("Asked Directly")
                }
            case "block": return tr("Answered \"No Such Name\"")
            default: return tr("Asked Through \(model.tunnelName(r.via))")
            }
        }
        // Opened, asked, and nothing came back: said first, with the way
        // it went, because a row that only names its way reads as "worked".
        let silent = r.hasNoAnswer ? tr("No Answer · ") : ""
        // The helper's phrase, the same as the policy list's.
        if let way = PolicyWayText.went(r) { return r.via == "block" ? way : silent + way }
        switch r.via {
        case "direct": return silent + tr("Directly")
        case "block": return tr("Blocked")
        default:
            // At home: handed to a policy of the router ("router:<name>").
            if r.via.hasPrefix("router:") { return silent + tr("By the Router's \(r.via.dropFirst(7))") }
            return silent + tr("Through \(model.tunnelName(r.via))")
        }
    }

    private func symbol(_ r: FlowRecord) -> String {
        if failed(r) { return "exclamationmark.triangle" }
        if r.isAbandoned { return "arrow.uturn.backward" }
        if r.hasNoAnswer { return "hourglass" }
        if r.isLookup {
            if r.via == "block" { return "nosign" }
            // Protected by the router: the same lock as a tunnel.
            if r.verdict.action == "router" { return "lock.shield" }
            return "text.magnifyingglass"
        }
        switch r.via {
        case "direct": return "arrow.right"
        case "block": return "nosign"
        default: return "lock.shield"
        }
    }
}

/// The sheet about a request or a connection.
private struct DetailSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var size: PresentationDetent
    /// A policy opened with a connection's rule added. Here, as the
    /// connection's own page goes once it has left the list.
    @State private var using: RuleUse?
    private let content: (Binding<RuleUse?>) -> Content

    /// large: there is much to see, and more comes.
    init(large: Bool = false, @ViewBuilder content: @escaping (Binding<RuleUse?>) -> Content) {
        // The automatic picture of a new rule needs the row that opens it.
        let pictured = ProcessInfo.processInfo.environment["SNAKE_TEST_NEW_RULE"] == "1"
        _size = State(initialValue: large || pictured ? .large : .medium)
        self.content = content
    }

    var body: some View {
        NavigationStack {
            content($using).toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $using) { PolicyEditor(policy: $0.policy, isNew: $0.isNew, before: $0.before, refused: true) }
        .presentationDetents([.medium, .large], selection: $size)
        .holdsNotices()
    }
}

/// What pages in Safari load. A policy opens over it.
private struct PagesSheet: View {
    @Environment(AppModel.self) private var model
    let pages: BrowserPagesState
    @State private var using: RuleUse?

    var body: some View {
        BrowserPagesView(state: pages, helper: model.helper) { record in
            UseInPolicy(record: record, config: model.config, profile: model.shownProfile,
                        intercepts: model.status?.knows("mitm_auto") == true, ready: model.ready) {
                UIPasteboard.general.string = $0
            } open: { using = $0 }
        }
        .sheet(item: $using) { PolicyEditor(policy: $0.policy, isNew: $0.isNew, before: $0.before, refused: true) }
        .holdsNotices()
    }
}

/// Everything the core noted about one connection.
private struct RecordForm<Requests: View>: View {
    @Environment(AppModel.self) private var model
    let record: FlowRecord
    let went: String
    @Binding var using: RuleUse?
    @ViewBuilder let requests: Requests

    var body: some View {
        Form {
            Section(record.isLookup ? tr("Lookup") : tr("Connection")) {
                if let name = record.name, !name.isEmpty {
                    LabeledContent(record.isLookup ? tr("Name") : tr("Site"), value: name)
                }
                LabeledContent(record.isLookup ? tr("Server Asked") : tr("Address"), value: record.dst)
                if let name = record.shownReverseName { LabeledContent("Reverse DNS Name", value: name) }
                if let answers = record.answers, !answers.isEmpty {
                    LabeledContent("Answer", value: answers.joined(separator: "\n"))
                }
                LabeledContent("Protocol", value: record.network.uppercased())
                LabeledContent("Time") {
                    Text(record.time, format: .dateTime.year().month().day().hour().minute().second())
                }
            }
            Section("Decision") {
                LabeledContent("Went", value: went)
                if let took = record.tookText { LabeledContent("Answered In", value: took) }
                if record.intercepted == true { LabeledContent(record.dst.hasSuffix(":80") ? "HTTP" : "HTTPS", value: tr("Opened by Snake")) }
                LabeledContent("Policy", value: record.verdict.policyName ?? tr("None"))
                if let rule = record.verdict.rule, !rule.isEmpty {
                    LabeledContent("Rule", value: rule)
                }
                if !record.verdict.tunnels.isEmpty {
                    LabeledContent("Policy's Tunnels",
                                   value: record.verdict.tunnels.map(model.tunnelName).joined(separator: tr(", then ")))
                }
                if let k = record.verdict.killSwitch {
                    LabeledContent("Kill Switch", value: k ? tr("On") : tr("Off"))
                }
            }
            requests
            if let error = record.error, !error.isEmpty {
                Section("Problem") {
                    Text(said(error)).foregroundStyle(.red)
                }
            }
            if !record.rules.isEmpty {
                Section {
                    UseInPolicy(record: record, config: model.config, profile: model.shownProfile,
                                intercepts: model.computer == nil && model.status?.knows("mitm_auto") == true,
                                ready: model.ready) {
                        UIPasteboard.general.string = $0
                    } open: { using = $0 }
                } header: {
                    Text("Use in a Policy")
                } footer: {
                    UseInPolicyNote(record: record)
                }
            }
            if model.computer == nil {
                Section {
                    Text("iOS does not tell which app made a connection, so none is shown.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("App") {
                    LabeledContent("Name", value: record.app.shownName.isEmpty ? tr("Unknown") : record.app.shownName)
                    if let path = record.app.path, !path.isEmpty { LabeledContent("Program", value: path) }
                    if let pid = record.app.pid { LabeledContent("Process ID", value: String(pid)) }
                }
            }
        }
        .textSelection(.enabled)
        .navigationTitle(record.isLookup ? tr("Lookup") : tr("Connection"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
