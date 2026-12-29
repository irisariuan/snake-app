import SnakeKit
import SwiftUI

/// The details panel of the Activity page: all about the selected
/// connection or request. The most important stands first, the rest is
/// folded.
struct ActivityPanel: View {
    @Environment(AppModel.self) private var model
    let shown: ActivityItem?
    let requests: [Exchange]
    /// Contents of requests are kept.
    let kept: Bool
    /// The helper can send requests again.
    let again: Bool
    @Binding var using: RuleUse?
    let open: (ActivityItem) -> Void
    let close: () -> Void
    @State private var part = RequestPart.overview

    var body: some View {
        switch shown {
        case .connection(let row)?:
            ConnectionPanel(row: row, requests: ActivityItem.requests(on: row.record, in: requests), using: $using, open: { open(.request($0)) }, close: close)
        case .request(let e)?:
            RequestPanel(host: model, exchange: e, policy: policy(of: e), kept: kept, again: again, part: $part, close: close) { connection(of: e) }
                .id(e.id)
        case nil:
            EmptyView()
        }
    }

    private func policy(of e: Exchange) -> Int? {
        guard let conn = e.conn else { return nil }
        return model.records.last { $0.conn == conn }?.verdict.policy
    }

    @ViewBuilder private func connection(of e: Exchange) -> some View {
        Section("Connection") {
            if let row = ActivityItem.row(of: e, in: ActivityRow.rows(for: model.records)) {
                Label(model.went(row.record), systemImage: model.symbol(row.record))
                PanelFact(tr("Policy"), row.record.verdict.policyName ?? tr("None"))
                Button("Show the Connection") { open(.connection(row)) }
            } else {
                Text("It is no longer in the list.").foregroundStyle(.secondary)
            }
        }
    }
}

/// Everything the helper knows about one connection or lookup.
private struct ConnectionPanel: View {
    @Environment(AppModel.self) private var model
    let row: ActivityRow
    let requests: [Exchange]
    @Binding var using: RuleUse?
    let open: (Exchange) -> Void
    let close: () -> Void
    // Open or folded, for every connection.
    @AppStorage("activityOpensConnection") private var opensConnection = false
    @AppStorage("activityOpensProgram") private var opensProgram = false
    @AppStorage("activityOpensDecision") private var opensDecision = false

    private var record: FlowRecord { row.record }

    var body: some View {
        Form {
            Section { FlowStepsView(record.steps(went: model.went(record), symbol: model.symbol(record))) }
            if !record.rules.isEmpty {
                Section {
                    RuleButtons(record: record, using: $using)
                } header: {
                    Text("Use in a Policy")
                } footer: {
                    UseInPolicyNote(record: record)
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
            Section {
                DisclosureGroup(record.isLookup ? tr("Lookup") : tr("Connection"), isExpanded: $opensConnection) { facts { connection } }
                DisclosureGroup("Program", isExpanded: $opensProgram) { facts { program } }
                DisclosureGroup("Decision", isExpanded: $opensDecision) { facts { decision } }
            }
        }
        .formStyle(.grouped)
        .id(row.id) // another one starts at its top
        .safeAreaBar(edge: .top) {
            PanelHeader(record.shownSite, detail: detail, close: close) {
                AppPicture(record.app, here: model.computer == nil)
            } below: {}
        }
    }

    private func facts(@ViewBuilder _ all: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { all() }.padding(.vertical, 4)
    }

    /// "Safari · TCP · 7:19:39 PM"
    private var detail: String {
        [record.app.shownName.isEmpty ? tr("Unknown") : record.app.shownName,
         record.isLookup ? "DNS" : record.network.uppercased(),
         record.time.formatted(.dateTime.hour().minute().second())].joined(separator: " · ")
    }

    @ViewBuilder private var connection: some View {
        PanelFact(tr("Time"), record.time.formatted(.dateTime.year().month().day().hour().minute().second()))
        PanelFact(tr("Protocol"), record.network.uppercased())
        if record.name?.isEmpty == false { PanelFact(tr("Name"), record.shownSite) }
        PanelFact(record.isLookup ? tr("Server Asked") : tr("Address"), record.dst)
        if let name = record.shownReverseName { PanelFact(tr("Reverse DNS Name"), name) }
        if !record.shownAnswers.isEmpty { PanelFact(tr("Answer"), record.shownAnswers.joined(separator: "\n")) }
        if let took = record.tookText { PanelFact(tr("Answered In"), took) }
        if record.intercepted == true { PanelFact(record.dst.hasSuffix(":80") ? "HTTP" : "HTTPS", tr("Opened by Snake")) }
        if let error = record.error, !error.isEmpty { PanelFact(tr("Problem"), said(error), warns: true) }
    }

    @ViewBuilder private var program: some View {
        PanelFact(tr("Name"), record.app.shownName.isEmpty ? tr("Unknown") : record.app.shownName)
        PanelFact(tr("Process ID"), record.app.pid.map(String.init) ?? tr("Unknown"))
        if let path = record.app.path, !path.isEmpty { PanelFact(tr("Program"), path) }
        if let id = record.app.id, !id.isEmpty { PanelFact(tr("Identifier"), id) }
        ForEach(Array(record.app.parents.enumerated()), id: \.offset) { i, parent in
            let pid = i < record.app.parentPIDs.count ? " (\(record.app.parentPIDs[i]))" : ""
            PanelFact(i == 0 ? tr("Started By") : tr("Then By"), parent + pid)
        }
        ForEach(record.app.owners, id: \.self) { PanelFact(tr("Works For"), $0) }
    }

    @ViewBuilder private var decision: some View {
        let verdict = record.verdict
        PanelFact(tr("Policy"), verdict.policyName ?? tr("None"))
        PanelFact(tr("Action"), action(verdict.action))
        if let rule = verdict.shownRule { PanelFact(tr("Matched Rule"), rule) }
        if !verdict.tunnels.isEmpty { PanelFact(tr("Tunnels, in Order"), verdict.tunnels.map(model.tunnelName).joined(separator: ", ")) }
        if let kill = verdict.killSwitch { PanelFact(tr("Kill Switch"), kill ? tr("On") : tr("Off")) }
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
