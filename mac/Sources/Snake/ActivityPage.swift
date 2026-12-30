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
/// The selection alone decides about the panel; no button in the toolbar
/// does. Selecting a row opens it, another row changes what is in it, and it
/// closes with its own button, Escape or a click beside the rows.
///
/// On macOS 27 the page's smallest size is set on the list itself,
/// inside the inspector. Around the inspector (or around the whole
/// split view) a smallest size makes macOS 27 lay the window's content
/// out wider than the window while the inspector slides in: everything
/// moves left, the sidebar with it, and jumps back on the last frame.
struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.seenWindow) private var seen
    @State private var search = ""
    @AppStorage("activityShowsLookups") private var showsLookups = true
    @State private var selected: ActivityItem.ID?
    /// The panel is open. It stays so when its row leaves the list (a
    /// search, or the helper dropping old records).
    @State private var showsDetails = false
    /// When the panel began to close, until macOS says that it has closed.
    @State private var closing: Date?
    /// What is in the panel, also while it closes.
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

    /// The list's smallest width. With the sidebar (200) that is the
    /// window's smallest width, 760, both ways: 560 alone, or 240 next
    /// to the details (320). It grows back only once the details have
    /// closed; earlier, the window would have to grow to fit both.
    private var listMinimum: CGFloat {
        showsDetails || !detailsAway ? PageMinimum.besideDetails : PageMinimum.width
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
                            ActivityRowView(record: row.record, went: model.went(row.record), symbol: model.symbol(row.record))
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
                .contextMenu(forSelectionType: ActivityItem.ID.self) { ids in
                    if let item = items.first(where: { ids.contains($0.id) }) { commands(item) }
                }
                .onChange(of: selected) { old, new in
                    if let new {
                        if let item = items.first(where: { $0.id == new }) { open(item) }
                    } else if items.contains(where: { $0.id == old }) {
                        close()
                    } // else its row left the list: nobody deselected it
                }
                .onChange(of: model.records) { renew() }
                .onChange(of: traffic.live.content) { closeGone() }
                .onChange(of: requests.isEmpty) { closeGone() }
                .onChange(of: showsDetails, initial: true) {
                    if showsDetails { detailsAway = false }
                }
                .inspector(isPresented: Binding(
                    get: { showsDetails },
                    set: { open in
                        // macOS reports here once the panel has closed,
                        // also when its edge was dragged.
                        guard !open else { return }
                        let ordered = closing != nil
                        closing = nil
                        if ordered, selected != nil { // a row was selected meanwhile
                            showsDetails = true
                            return
                        }
                        (selected, showsDetails, shown) = (nil, false, nil)
                        detailsAway = true
                    })) {
                    ActivityPanel(shown: shown, requests: requests, kept: traffic.live.content, again: again, using: $using, open: open, close: close)
                        .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
                }
            }
        }
        // Not a shortcut of the close button: that would take Escape from the
        // search field.
        .onExitCommand(perform: showsDetails ? { close() } : nil)
        .navigationTitle(model.title(.activity))
        .sheet(item: $using) { PolicyEditor(policy: $0.policy, isNew: $0.isNew, before: $0.before, refused: true) }
        .sheet(isPresented: $showingPages) { PagesSheet(pages: pages) }
        .task {
            // Another computer's page reads all it shows itself.
            while model.computer == nil, !Task.isCancelled {
                await model.readActivity()
                await seen.pause(.seconds(2))
            }
        }
        .followsBrowserPages(pages, model.helper, when: followsPages)
        .followsInterception(interception, model.helper, here: false, when: seen.isSeen && followsInterception)
        // Also while nobody can see it: the helper keeps requests only while
        // somebody asks for them, and the browser they come from is in front.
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
        }
    }

    /// Cleared, or switched off: the details of a request go too, with
    /// what they hold.
    private func closeGone() {
        guard case .request(let e)? = shown, requests.isEmpty || !traffic.live.content, !requests.contains(where: { $0.id == e.id }) else { return }
        close()
        shown = nil // now, not once the panel has closed
    }

    /// A connection goes on after it was clicked: it is answered, or fails.
    private func renew() {
        guard case .connection(let old)? = shown,
              let new = ActivityRow.rows(for: model.records).first(where: { $0.id == old.id }), new != old else { return }
        shown = .connection(new)
    }

    private func close() {
        selected = nil
        if showsDetails { closing = .now }
        showsDetails = false
    }

    @ViewBuilder private func commands(_ item: ActivityItem) -> some View {
        if !showsDetails || selected != item.id {
            Button("Show Details", systemImage: "sidebar.trailing") { open(item) }
        }
        if case .connection(let row) = item { RuleButtons(record: row.record, using: $using) }
    }

    /// Its row may be hidden by the search.
    private func open(_ item: ActivityItem) {
        shown = item
        selected = item.id
        // One that closes goes on closing whatever it is told, and opens again
        // once it has closed. Should macOS not say so, the next row opens it.
        if let since = closing, since.timeIntervalSinceNow > -3 { return } // a busy Mac takes over a second
        closing = nil
        showsDetails = true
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
struct RuleButtons: View {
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
