import SnakeMobile
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var detail: Row?

    struct Row: Identifiable {
        let id: String
        let record: FlowRecord
    }

    /// Newest first.
    private var rows: [Row] {
        let needle = search.lowercased()
        return model.records.enumerated().reversed().compactMap { i, r in
            if !needle.isEmpty {
                let hay = [r.name ?? "", r.dst, r.verdict.policyName ?? "", r.via].joined(separator: " ").lowercased()
                if !hay.contains(needle) { return nil }
            }
            return Row(id: "\(r.time.timeIntervalSince1970)-\(r.dst)-\(i)", record: r)
        }
    }

    var body: some View {
        Group {
            if model.status == nil {
                CoreMissing()
            } else {
                let rows = rows
                List(rows) { row in
                    let r = row.record
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(r.name ?? r.dst)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(r.time, format: .dateTime.hour().minute().second())
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Label(went(r), systemImage: symbol(r))
                            .font(.caption)
                            .foregroundStyle(failed(r) ? .red : .secondary)
                        Text("\(r.network.uppercased()) \(r.dst)" + (r.verdict.policyName.map { ", policy \($0)" } ?? ", no policy"))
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
                .sheet(item: $detail) { row in
                    RecordDetail(record: row.record, went: went(row.record))
                }
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView(
                            search.isEmpty ? "No Connections Yet" : "Nothing Found",
                            systemImage: "list.bullet.rectangle",
                            description: Text(search.isEmpty
                                ? (model.routing ? "New connections from this \(deviceName) appear here."
                                                 : "Switch Snake on to see where connections go.")
                                : "No connection matches “\(search)”."))
                    }
                }
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $search, prompt: "Site, address or policy")
    }

    private func failed(_ r: FlowRecord) -> Bool { r.error?.isEmpty == false }

    private func went(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return "Failed: \(error)" }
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
        if failed(r) { return "exclamationmark.triangle" }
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
                Section("Connection") {
                    if let name = record.name, !name.isEmpty {
                        LabeledContent("Site", value: name)
                    }
                    LabeledContent("Address", value: record.dst)
                    LabeledContent("Protocol", value: record.network.uppercased())
                    LabeledContent("Time") {
                        Text(record.time, format: .dateTime.year().month().day().hour().minute().second())
                    }
                }
                Section("Decision") {
                    LabeledContent("Went", value: went)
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
                Section {
                    Text("iOS does not tell which app made a connection, so none is shown.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
