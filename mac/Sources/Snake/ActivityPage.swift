import AppKit
import SnakeKit
import SwiftUI

/// The Activity page: the list of connections and of the requests in those
/// that Snake opened, and the details of the selected one in an inspector.
///
/// The layout is the one Apple describes for an inspector next to a
/// sidebar ("Inspectors in SwiftUI", WWDC23): the inspector is set on
/// the content of the split view's detail column, so it takes its room
/// from the list and leaves the sidebar alone.
///
/// On macOS 27 the page's smallest size is set on the list itself,
/// inside the inspector. Around the inspector (or around the whole
/// split view) a smallest size makes macOS 27 lay the window's content
/// out wider than the window while the inspector slides in: everything
/// moves left, the sidebar with it, and jumps back on the last frame.
struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @AppStorage("activityShowsLookups") private var showsLookups = true
    /// Off when the person closed the details; rows can still be selected.
    @AppStorage("activityShowsDetails") private var showsDetails = true
    @State private var selected: ActivityItem.ID?
    /// What is in the inspector, kept as it was when clicked: its row can
    /// leave the list (a search, or the helper dropping old records) while
    /// the details stay.
    @State private var shown: ActivityItem?
    /// A policy opened with a connection's rule added.
    @State private var using: RuleUse?
    @State private var traffic = LiveTrafficState()
    @State private var interception = InterceptionState()
    @State private var pages = BrowserPagesState()
    @State private var showingPages = false
    /// False from the moment the details open until they have closed.
    @State private var detailsAway = true

    /// Newest first.
    private var rows: [ActivityRow] {
        let needle = search.lowercased()
        return ActivityRow.rows(for: model.records).filter { row in
            let r = row.record
            if r.isLookup && !showsLookups { return false }
            if needle.isEmpty { return true }
            let hay = [r.isLookup ? "dns lookup" : "", r.app.pid.map(String.init) ?? "", r.app.displayName, r.app.path ?? "", r.app.startedBy ?? "", r.app.worksFor ?? "", r.name ?? "", r.shownReverseName ?? "", r.dst, r.verdict.policyName ?? ""]
                .joined(separator: " ").lowercased()
            return hay.contains(needle)
        }
    }

    /// Requests are only this Mac's own.
    private var requests: [Exchange] { model.computer == nil ? traffic.live.events : [] }
    private var showsTraffic: Bool { model.computer == nil && (model.config.intercepts.isOn || !requests.isEmpty || followsPages && pages.full) }
    private var unable: String? {
        LiveTrafficBar.unable(known: model.status?.knows("mitm_activity") ?? true, running: model.status?.stopped != true)
    }

    /// The sites that are left alone are only this Mac's own too.
    private var followsInterception: Bool { model.computer == nil && model.config.intercepts.isOn && model.status?.knows("mitm") == true }

    /// What the browser told of its pages is only this Mac's own too.
    private var followsPages: Bool { model.computer == nil && model.status?.knows("browser_pages") == true && model.status?.stopped != true }
    private var showsPages: Bool { followsPages && !pages.list.pages.isEmpty }
    /// Something stands above the list.
    private var hasTop: Bool { showsTraffic || followsInterception || showsPages }

    private var again: Bool { model.status?.canSendAgain ?? true }

    private var items: [ActivityItem] {
        let needle = search.lowercased()
        return ActivityItem.list(rows, requests.filter { ActivityItem.found($0, needle) })
    }

    private var detailsOpen: Bool { showsDetails && selected != nil }

    /// The list's smallest width. With the sidebar (200) that is the
    /// window's smallest width, 760, both ways: 560 alone, or 240 next
    /// to the details (320). It grows back only once the details have
    /// closed; earlier, the window would have to grow to fit both.
    private var listMinimum: CGFloat {
        detailsOpen || !detailsAway ? PageMinimum.besideDetails : PageMinimum.width
    }

    /// Why the list is empty.
    @ViewBuilder private var nothing: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if let problem = model.activityProblem {
            ContentUnavailableView(model.title(.activity), systemImage: "exclamationmark.triangle", description: Text(problem))
        } else if model.recordsRead || model.status?.stopped == true {
            ContentUnavailableView(
                "No Connections Yet", systemImage: "list.bullet.rectangle",
                description: Text("New connections from \(model.here) appear here."))
        }
    }

    var body: some View {
        let items = items
        Group {
            if model.status == nil {
                HelperMissing()
                    .pageMinimum(searchField: true)
            } else {
                // A list, not a Table: a Table row keeps one height and
                // clips taller content (a long failure, an app with its
                // detail line), while a list row grows to fit.
                List(selection: $selected) {
                    if showsTraffic {
                        LiveTrafficBar(state: traffic, helper: model.helper, unable: unable, again: again, answers: model.status?.canPauseAnswers ?? true, browser: followsPages && pages.full) { model.tell($0) }
                            .selectionDisabled()
                    }
                    if showsPages {
                        BrowserPagesRow(state: pages) { showingPages = true }
                            .selectionDisabled()
                    }
                    if followsInterception {
                        LeftAloneGroup(state: interception) {
                            Task { if let why = await interception.askAgain(model.helper) { model.tell(why) } }
                        }
                        .selectionDisabled()
                    }
                    // Below what stands above the list: over it, the words covered it.
                    if items.isEmpty, hasTop {
                        nothing
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                    }
                    ForEach(items) { item in
                        switch item {
                        case .connection(let row):
                            ActivityRowView(record: row.record, went: went(row.record), symbol: symbol(row.record))
                                .contextMenu { RuleButtons(record: row.record, using: $using) }
                        case .request(let e):
                            RequestRowView(exchange: e)
                        }
                    }
                }
                // No stripes: macOS draws them on to the bottom of the
                // window, below the last row and behind the empty message.
                .listStyle(.inset)
                .overlay {
                    if items.isEmpty, !hasTop { nothing }
                }
                .listMinimum(listMinimum)
                // For the automatic pictures: SNAKE_TEST_DETAIL=1 opens the newest row.
                .onChange(of: model.records.count, initial: true) {
                    guard selected == nil, ProcessInfo.processInfo.environment["SNAKE_TEST_DETAIL"] == "1",
                          let first = items.first else { return }
                    selected = first.id
                }
                .onChange(of: selected) {
                    if let id = selected, let item = items.first(where: { $0.id == id }) { shown = item }
                }
                .onChange(of: traffic.live.content) { closeGone() }
                .onChange(of: requests.isEmpty) { closeGone() }
                .onChange(of: detailsOpen, initial: true) {
                    if detailsOpen { detailsAway = false }
                }
                .inspector(isPresented: Binding(
                    get: { detailsOpen },
                    set: { open in
                        // macOS reports here once the inspector has
                        // closed. With a row still selected, it was the
                        // person who closed it (by dragging its edge).
                        guard !open else { return }
                        if selected != nil { showsDetails = false }
                        detailsAway = true
                    })) {
                    Group {
                        switch shown {
                        case .connection(let row)?:
                            let r = row.record
                            ActivityDetail(record: r, went: went(r), symbol: symbol(r), tunnels: r.verdict.tunnels.map(model.tunnelName),
                                           requests: ActivityItem.requests(on: r, in: requests), using: $using, open: { open(.request($0)) })
                        case .request(let e)?:
                            ExchangeForm(host: model, exchange: e, policy: policy(of: e), kept: traffic.live.content, again: again) { connection(of: e) }
                                .id(e.id)
                        case nil:
                            EmptyView()
                        }
                    }
                    .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
                }
            }
        }
        .navigationTitle(model.title(.activity))
        .sheet(item: $using) { PolicyEditor(policy: $0.policy, isNew: $0.isNew, before: $0.before, refused: true) }
        .sheet(isPresented: $showingPages) { PagesSheet(pages: pages) }
        .task {
            // Another computer's page reads all it shows itself.
            while model.computer == nil, !Task.isCancelled {
                await model.readActivity()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .followsBrowserPages(pages, model.helper, when: followsPages)
        .followsInterception(interception, model.helper, here: false, when: followsInterception)
        .followsLiveTraffic(traffic, model.helper, when: showsTraffic && unable == nil && model.status != nil)
        .task {
            if model.demo, let e = await traffic.openForTest(model.helper) { open(.request(e)) }
        }
        .searchable(text: $search, prompt: "App, PID, site, policy or DNS")
        .toolbar {
            ToolbarItem {
                Toggle("Show DNS Lookups", systemImage: "text.magnifyingglass", isOn: $showsLookups)
                    .help(showsLookups ? tr("Hide DNS lookups") : tr("Show DNS lookups"))
            }
            ToolbarItem {
                Toggle("Show Details", systemImage: "sidebar.trailing", isOn: $showsDetails)
                    .help(showsDetails ? tr("Hide the details of the selected connection") : tr("Show the details of the selected connection"))
            }
        }
    }

    /// Cleared, or switched off: the details of a request go too, with
    /// what they hold.
    private func closeGone() {
        guard case .request(let e)? = shown, requests.isEmpty || !traffic.live.content, !requests.contains(where: { $0.id == e.id }) else { return }
        selected = nil
        shown = nil
    }

    /// Its row may be hidden by the search.
    private func open(_ item: ActivityItem) {
        shown = item
        selected = item.id
    }

    private func policy(of e: Exchange) -> Int? {
        guard let conn = e.conn else { return nil }
        return model.records.last { $0.conn == conn }?.verdict.policy
    }

    @ViewBuilder private func connection(of e: Exchange) -> some View {
        Section("Connection") {
            if let row = ActivityItem.row(of: e, in: ActivityRow.rows(for: model.records)) {
                LabeledContent("Went") { Label(went(row.record), systemImage: symbol(row.record)) }
                LabeledContent("Policy", value: row.record.verdict.policyName ?? tr("None"))
                Button("Show the Connection") { open(.connection(row)) }
            } else {
                Text("It is no longer in the list.").foregroundStyle(.secondary)
            }
        }
    }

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
        if let error = r.error, !error.isEmpty { return "exclamationmark.triangle" }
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

private extension View {
    @ViewBuilder func listMinimum(_ width: CGFloat) -> some View {
        if PageMinimum.insidePages {
            frame(minWidth: width, minHeight: PageMinimum.height)
        } else {
            self
        }
    }
}

/// One connection: the time and process ID on the left; the program,
/// where it went and the policy on the right. Every line wraps at
/// words, so the row is as tall as it needs at any window width.
private struct ActivityRowView: View {
    let record: FlowRecord
    let went: String
    let symbol: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(record.time, format: .dateTime.hour().minute().second())
                Text(verbatim: record.app.pid.map { "PID \($0)" } ?? "PID –")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(record.app.parentPIDs.isEmpty ? tr("Process ID")
                        : tr("Process ID; started by ") + record.app.parentPIDs.map(String.init).joined(separator: tr(", then ")))
            }
            .monospacedDigit()
            .frame(width: 84, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(record.app.shownName.isEmpty ? tr("Unknown") : record.app.shownName)
                        .fontWeight(.medium)
                    if let detail = record.app.shownDetail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .help((([record.app.path ?? ""] + record.app.parents).joined(separator: tr("\nstarted by "))
                    + record.app.owners.map { tr("\nworking for \($0)") }.joined()))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if record.isLookup {
                        Text("DNS")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 4)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Text(record.name ?? record.dst)
                        .foregroundStyle(.secondary)
                    if let answers = record.answers, !answers.isEmpty {
                        Text("→ " + answers.joined(separator: ", "))
                            .foregroundStyle(.tertiary)
                    }
                }
                .help(record.isLookup ? tr("Lookup asked of \(record.dst) over \(record.network.uppercased())") : "\(record.network) \(record.dst)")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Label(went, systemImage: symbol)
                    Text("·").foregroundStyle(.tertiary)
                    Text(record.verdict.policyName ?? tr("No Policy"))
                        .foregroundStyle(record.verdict.matched ? .primary : .secondary)
                    if let took = record.tookText {
                        Text("·").foregroundStyle(.tertiary)
                        Text(took)
                            .monospacedDigit()
                            .foregroundStyle((record.tookMs ?? 0) >= 1000 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
    }
}

/// One request in a connection that Snake opened.
private struct RequestRowView: View {
    let exchange: Exchange

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(exchange.time, format: .dateTime.hour().minute().second())
                .monospacedDigit()
                .frame(width: 84, alignment: .trailing)
            RequestLines(exchange: exchange)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
    }
}

/// What can be done with a connection's rules. On another computer they
/// change that computer's policies.
private struct RuleButtons: View {
    @Environment(AppModel.self) private var model
    let record: FlowRecord
    @Binding var using: RuleUse?

    var body: some View {
        UseInPolicy(record: record, config: model.config, profile: model.shownProfile,
                    intercepts: model.computer == nil && model.status?.knows("mitm_auto") == true,
                    ready: model.status != nil) { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } open: { using = $0 }
    }
}

/// What pages in the browser load. A policy opens over it.
private struct PagesSheet: View {
    @Environment(AppModel.self) private var model
    let pages: BrowserPagesState
    @State private var using: RuleUse?

    var body: some View {
        BrowserPagesView(state: pages, helper: model.helper) { RuleButtons(record: $0, using: $using) }
            .sheet(item: $using) { PolicyEditor(policy: $0.policy, isNew: $0.isNew, before: $0.before, refused: true) }
    }
}

/// Everything the helper knows about one connection.
private struct ActivityDetail: View {
    let record: FlowRecord
    let went: String
    let symbol: String
    let tunnels: [String]
    let requests: [Exchange]
    @Binding var using: RuleUse?
    let open: (Exchange) -> Void

    var body: some View {
        Form {
            Section(record.isLookup ? tr("Lookup") : tr("Connection")) {
                LabeledContent("Time") {
                    Text(record.time, format: .dateTime.year().month().day().hour().minute().second())
                }
                LabeledContent("Protocol", value: record.network.uppercased())
                if let name = record.name { LabeledContent("Name", value: name) }
                LabeledContent(record.isLookup ? tr("Server Asked") : tr("Address"), value: record.dst)
                if let name = record.shownReverseName { LabeledContent("Reverse DNS Name", value: name) }
                if let answers = record.answers, !answers.isEmpty {
                    LabeledContent("Answer", value: answers.joined(separator: "\n"))
                }
                LabeledContent("Went") { Label(went, systemImage: symbol) }
                if let took = record.tookText { LabeledContent("Answered In", value: took) }
                if record.intercepted == true { LabeledContent(record.dst.hasSuffix(":80") ? "HTTP" : "HTTPS", value: tr("Opened by Snake")) }
                if let error = record.error, !error.isEmpty {
                    LabeledContent("Problem", value: said(error))
                }
            }
            if !requests.isEmpty {
                Section("Requests") {
                    ForEach(requests) { e in
                        Button { open(e) } label: {
                            RequestLines(exchange: e)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Section("Program") {
                LabeledContent("Name", value: record.app.shownName.isEmpty ? tr("Unknown") : record.app.shownName)
                LabeledContent("Process ID", value: record.app.pid.map(String.init) ?? tr("Unknown"))
                if let path = record.app.path, !path.isEmpty { LabeledContent("Program", value: path) }
                if let id = record.app.id, !id.isEmpty { LabeledContent("Identifier", value: id) }
                ForEach(Array(record.app.parents.enumerated()), id: \.offset) { i, parent in
                    let pid = i < record.app.parentPIDs.count ? " (\(record.app.parentPIDs[i]))" : ""
                    LabeledContent(i == 0 ? tr("Started By") : tr("Then By"), value: parent + pid)
                }
                ForEach(record.app.owners, id: \.self) { owner in
                    LabeledContent("Works For", value: owner)
                }
            }
            Section("Decision") {
                LabeledContent("Policy", value: record.verdict.policyName ?? tr("None"))
                LabeledContent("Action", value: action(record.verdict.action))
                if let rule = record.verdict.rule, !rule.isEmpty { LabeledContent("Matched Rule", value: rule) }
                if !tunnels.isEmpty { LabeledContent("Tunnels, in Order", value: tunnels.joined(separator: ", ")) }
                if let kill = record.verdict.killSwitch { LabeledContent("Kill Switch", value: kill ? tr("On") : tr("Off")) }
            }
            if !record.rules.isEmpty {
                Section {
                    RuleButtons(record: record, using: $using)
                } header: {
                    Text("Use in a Policy")
                } footer: {
                    UseInPolicyNote(record: record)
                }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
    }

    private func action(_ a: String) -> String {
        switch a {
        case "direct": tr("Direct")
        case "block": tr("Block")
        case "tunnel": tr("Tunnel")
        case "router": tr("Router")
        default: a.capitalized
        }
    }
}
