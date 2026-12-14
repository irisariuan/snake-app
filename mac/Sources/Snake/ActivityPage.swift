import SnakeKit
import SwiftUI

struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    /// The window's sidebar: hidden while the details are open in a
    /// narrow window, shown again when they close.
    @Binding var sidebar: NavigationSplitViewVisibility
    let windowWidth: CGFloat
    /// True while the sidebar is hidden for the details (by this page or
    /// by macOS) and should come back when they close.
    @State private var hidSidebar = false
    @State private var search = ""
    @AppStorage("activityShowsLookups") private var showsLookups = true
    @State private var selected: Row.ID?
    /// The connection shown in the inspector, kept as it was clicked (rows move as new ones come in).
    @State private var detail: FlowRecord?

    struct Row: Identifiable {
        let id: String
        let record: FlowRecord
    }

    /// Newest first.
    private var rows: [Row] {
        let needle = search.lowercased()
        return model.records.enumerated().reversed().compactMap { i, r in
            if r.isLookup && !showsLookups { return nil }
            if !needle.isEmpty {
                let hay = [r.isLookup ? "dns lookup" : "", r.app.pid.map(String.init) ?? "", r.app.displayName, r.app.path ?? "", r.app.startedBy ?? "", r.app.worksFor ?? "", r.name ?? "", r.dst, r.verdict.policyName ?? ""]
                    .joined(separator: " ").lowercased()
                if !hay.contains(needle) { return nil }
            }
            return Row(id: "\(r.time.timeIntervalSince1970)-\(r.dst)-\(i)", record: r)
        }
    }

    var body: some View {
        Group {
            if model.status == nil {
                HelperMissing()
            } else {
                // A list, not a Table: a Table row keeps one height and
                // clips taller content (a long failure, an app with its
                // detail line), while a list row grows to fit.
                List(selection: $selected) {
                    ForEach(rows) { row in
                        ActivityRow(record: row.record, went: went(row.record), symbol: symbol(row.record))
                    }
                }
                // No stripes: macOS draws them on to the bottom of the
                // window, below the last row and behind the empty message.
                .listStyle(.inset)
                // For the automatic pictures: SNAKE_TEST_DETAIL=1 opens the newest row.
                .onChange(of: model.records.count, initial: true) {
                    guard detail == nil, ProcessInfo.processInfo.environment["SNAKE_TEST_DETAIL"] == "1",
                          let first = rows.first else { return }
                    selected = first.id
                    // SNAKE_TEST_CLOSE=<seconds> closes it again after that long.
                    if let wait = ProcessInfo.processInfo.environment["SNAKE_TEST_CLOSE"].flatMap(Double.init) {
                        Task {
                            try? await Task.sleep(for: .seconds(wait))
                            detail = nil
                            selected = nil
                        }
                    }
                }
                .onChange(of: selected) {
                    if let id = selected, let row = rows.first(where: { $0.id == id }) { detail = row.record }
                }
                .onChange(of: detail != nil) { detailChanged() }
                .onChange(of: narrow) { widthChanged() }
                .onDisappear { showSidebarAgain() }
                .inspector(isPresented: Binding(
                    get: { detail != nil },
                    set: { if !$0 { detail = nil; selected = nil } })) {
                    if let detail {
                        ActivityDetail(record: detail, went: went(detail), symbol: symbol(detail),
                                       tunnels: detail.verdict.tunnels.map(model.tunnelName))
                            .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
                    }
                }
                .overlay {
                    if rows.isEmpty && !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else if rows.isEmpty {
                        ContentUnavailableView(
                            "No Connections Yet", systemImage: "list.bullet.rectangle",
                            description: Text("New connections from this Mac appear here."))
                    }
                }
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $search, prompt: "App, PID, site, policy or DNS")
        .toolbar {
            ToolbarItem {
                Toggle("Show DNS Lookups", systemImage: "text.magnifyingglass", isOn: $showsLookups)
                    .help(showsLookups ? "Hide DNS lookups" : "Show DNS lookups")
            }
        }
    }

    /// Too narrow for the sidebar, the list and the details side by
    /// side: sidebar ideal 200 + a list of 360 + details ideal 320.
    /// macOS may hide the sidebar itself a little above this (seen at
    /// 900 on the CI runner); the bound visibility keeps that too.
    private var narrow: Bool { windowWidth > 0 && windowWidth < 880 }

    /// The details opened or closed: remember to bring the sidebar back
    /// if it was showing, and hide it in a narrow window.
    private func detailChanged() {
        if detail != nil {
            hidSidebar = sidebar != .detailOnly
            if narrow { sidebar = .detailOnly }
        } else {
            showSidebarAgain()
        }
    }

    /// The window crossed the narrow width with the details open.
    /// Acts only on that change, so a sidebar the person shows or
    /// hides by hand stays as they left it.
    private func widthChanged() {
        guard detail != nil else { return }
        if narrow {
            guard sidebar != .detailOnly else { return }
            hidSidebar = true
            sidebar = .detailOnly
        } else {
            showSidebarAgain()
        }
    }

    private func showSidebarAgain() {
        guard hidSidebar else { return }
        hidSidebar = false
        sidebar = .all
    }

    private func went(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return "Failed: \(error)" }
        // Apps try several addresses at once and drop the slower tries
        // (Happy Eyeballs, RFC 8305): not a failure.
        if r.isAbandoned { return "Not Used: the App Connected Another Way" }
        if r.isLookup {
            switch r.via {
            case "direct":
                // At home the router resolves for a policy it carries;
                // for a blocked app the connection is what gets refused.
                switch r.verdict.action {
                case "router":
                    // The lookup goes out as usual; the router carries the
                    // app's connections through its policy's tunnel.
                    let carrier = r.verdict.routerPolicy.map { "the Router’s “\($0)”" } ?? "the Router"
                    return "Asked Directly · App Protected by \(carrier)"
                case "block": return "Asked Directly, Connections Blocked"
                default: return "Asked Directly"
                }
            case "block": return "Answered \"No Such Name\""
            default: return "Asked Through \(model.tunnelName(r.via))"
            }
        }
        switch r.via {
        case "direct": return "Directly"
        case "block": return "Blocked"
        default:
            // At home: handed to a policy of the router ("router:<name>").
            if r.via.hasPrefix("router:") { return "By the Router's \(r.via.dropFirst(7))" }
            return "Through \(model.tunnelName(r.via))"
        }
    }

    private func symbol(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return "exclamationmark.triangle" }
        if r.isAbandoned { return "arrow.uturn.backward" }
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

/// One connection: the time and process ID on the left; the program,
/// where it went and the policy on the right. Every line wraps at
/// words, so the row is as tall as it needs at any window width.
private struct ActivityRow: View {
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
                    .help(record.app.parentPIDs.isEmpty ? "Process ID"
                        : "Process ID; started by " + record.app.parentPIDs.map(String.init).joined(separator: ", then "))
            }
            .monospacedDigit()
            .frame(width: 84, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(record.app.shownName.isEmpty ? "Unknown" : record.app.shownName)
                        .fontWeight(.medium)
                    if let detail = record.app.shownDetail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .help((([record.app.path ?? ""] + record.app.parents).joined(separator: "\nstarted by ")
                    + record.app.owners.map { "\nworking for \($0)" }.joined()))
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
                .help(record.isLookup ? "Lookup asked of \(record.dst) over \(record.network.uppercased())" : "\(record.network) \(record.dst)")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Label(went, systemImage: symbol)
                    Text("·").foregroundStyle(.tertiary)
                    Text(record.verdict.policyName ?? "No Policy")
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

/// Everything the helper knows about one connection.
private struct ActivityDetail: View {
    let record: FlowRecord
    let went: String
    let symbol: String
    let tunnels: [String]

    var body: some View {
        Form {
            Section(record.isLookup ? "Lookup" : "Connection") {
                LabeledContent("Time") {
                    Text(record.time, format: .dateTime.year().month().day().hour().minute().second())
                }
                LabeledContent("Protocol", value: record.network.uppercased())
                if let name = record.name { LabeledContent("Name", value: name) }
                LabeledContent(record.isLookup ? "Server Asked" : "Address", value: record.dst)
                if let answers = record.answers, !answers.isEmpty {
                    LabeledContent("Answer", value: answers.joined(separator: "\n"))
                }
                LabeledContent("Went") { Label(went, systemImage: symbol) }
                if let took = record.tookText { LabeledContent("Answered In", value: took) }
                if let error = record.error, !error.isEmpty {
                    LabeledContent("Problem", value: error)
                }
            }
            Section("Program") {
                LabeledContent("Name", value: record.app.shownName.isEmpty ? "Unknown" : record.app.shownName)
                LabeledContent("Process ID", value: record.app.pid.map(String.init) ?? "Unknown")
                if let path = record.app.path, !path.isEmpty { LabeledContent("Program", value: path) }
                if let id = record.app.id, !id.isEmpty { LabeledContent("Identifier", value: id) }
                ForEach(Array(record.app.parents.enumerated()), id: \.offset) { i, parent in
                    let pid = i < record.app.parentPIDs.count ? " (\(record.app.parentPIDs[i]))" : ""
                    LabeledContent(i == 0 ? "Started By" : "Then By", value: parent + pid)
                }
                ForEach(record.app.owners, id: \.self) { owner in
                    LabeledContent("Works For", value: owner)
                }
            }
            Section("Decision") {
                LabeledContent("Policy", value: record.verdict.policyName ?? "None")
                LabeledContent("Action", value: record.verdict.action.capitalized)
                if let rule = record.verdict.rule, !rule.isEmpty { LabeledContent("Matched Rule", value: rule) }
                if !tunnels.isEmpty { LabeledContent("Tunnels, in Order", value: tunnels.joined(separator: ", ")) }
                if let kill = record.verdict.killSwitch { LabeledContent("Kill Switch", value: kill ? "On" : "Off") }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
    }
}
