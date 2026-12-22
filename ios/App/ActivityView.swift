import SnakeMobile
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var detail: ActivityRow?
    @AppStorage("activityShowsLookups") private var showsLookups = true

    /// Newest first. A row keeps its name as new records come in, so the
    /// list and an open detail stay with theirs (as on the Mac).
    private var rows: [ActivityRow] {
        let needle = search.lowercased()
        return ActivityRow.rows(for: model.records).filter { row in
            let r = row.record
            if r.isLookup && !showsLookups { return false }
            if needle.isEmpty { return true }
            let hay = [r.isLookup ? "dns lookup" : "", r.app.shownName, r.app.path ?? "", r.name ?? "", r.dst, r.verdict.policyName ?? "", r.via].joined(separator: " ").lowercased()
            return hay.contains(needle)
        }
    }

    var body: some View {
        // Not a Group: an open sheet would go when what it shows changes.
        ZStack {
            if !model.ready {
                CoreMissing()
            } else {
                let rows = rows
                List(rows) { row in
                    let r = row.record
                    VStack(alignment: .leading, spacing: 3) {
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
                        Text(app(r) + (r.isLookup ? "asked of " : "") + "\(r.network.uppercased()) \(r.dst)" + (r.verdict.policyName.map { ", policy \($0)" } ?? ", no policy"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { detail = row }
                    .accessibilityAddTraits(.isButton)
                }
                .overlay {
                    if rows.isEmpty && !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else if rows.isEmpty {
                        ContentUnavailableView(
                            "No Connections Yet",
                            systemImage: "list.bullet.rectangle",
                            description: Text(model.routing ? "New connections from \(model.here) appear here."
                                                            : "Switch Snake on to see where connections go."))
                    }
                }
            }
        }
        .sheet(item: $detail) { row in
            RecordDetail(record: row.record, went: went(row.record))
        }
        .navigationTitle(model.title("Activity"))
        .reads(.activity, of: model)
        .searchable(text: $search, prompt: "Site, address, policy or DNS")
        .toolbar {
            ToolbarItem {
                Toggle("Show DNS Lookups", systemImage: "text.magnifyingglass", isOn: $showsLookups)
            }
        }
    }

    /// The app, on a computer: iOS does not tell this device's.
    private func app(_ r: FlowRecord) -> String {
        model.computer == nil || r.app.shownName.isEmpty ? "" : r.app.shownName + " · "
    }

    private func failed(_ r: FlowRecord) -> Bool { r.error?.isEmpty == false }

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
        // Opened, asked, and nothing came back: said first, with the way
        // it went, because a row that only names its way reads as "worked".
        let silent = r.hasNoAnswer ? "No Answer · " : ""
        // The helper's phrase, the same as the policy list's.
        if let way = PolicyWayText.went(r) { return r.via == "block" ? way : silent + way }
        switch r.via {
        case "direct": return silent + "Directly"
        case "block": return "Blocked"
        default:
            // At home: handed to a policy of the router ("router:<name>").
            if r.via.hasPrefix("router:") { return silent + "By the Router's \(r.via.dropFirst(7))" }
            return silent + "Through \(model.tunnelName(r.via))"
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

/// Everything the core noted about one connection.
struct RecordDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let record: FlowRecord
    let went: String

    var body: some View {
        NavigationStack {
            Form {
                Section(record.isLookup ? "Lookup" : "Connection") {
                    if let name = record.name, !name.isEmpty {
                        LabeledContent(record.isLookup ? "Name" : "Site", value: name)
                    }
                    LabeledContent(record.isLookup ? "Server Asked" : "Address", value: record.dst)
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
                    LabeledContent("Policy", value: record.verdict.policyName ?? "None")
                    if let rule = record.verdict.rule, !rule.isEmpty {
                        LabeledContent("Rule", value: rule)
                    }
                    if !record.verdict.tunnels.isEmpty {
                        LabeledContent("Policy's Tunnels",
                                       value: record.verdict.tunnels.map(model.tunnelName).joined(separator: ", then "))
                    }
                    if let k = record.verdict.killSwitch {
                        LabeledContent("Kill Switch", value: k ? "On" : "Off")
                    }
                }
                if let error = record.error, !error.isEmpty {
                    Section("Problem") {
                        Text(error).foregroundStyle(.red)
                    }
                }
                if !record.rules.isEmpty {
                    Section {
                        ForEach(record.rules) { rule in
                            Button("Copy Rule for \(rule.subject)", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = rule.text
                            }
                        }
                    } header: {
                        Text("Use in a Policy")
                    } footer: {
                        Text("Paste a copied rule into a policy’s rules.")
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
                        LabeledContent("Name", value: record.app.shownName.isEmpty ? "Unknown" : record.app.shownName)
                        if let path = record.app.path, !path.isEmpty { LabeledContent("Program", value: path) }
                        if let pid = record.app.pid { LabeledContent("Process ID", value: String(pid)) }
                    }
                }
            }
            .textSelection(.enabled)
            .navigationTitle(record.isLookup ? "Lookup" : "Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .holdsNotices()
    }
}
