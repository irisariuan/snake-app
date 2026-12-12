import SnakeKit
import SwiftUI

struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    struct Row: Identifiable {
        let id: String
        let record: FlowRecord
    }

    /// Newest first.
    private var rows: [Row] {
        let needle = search.lowercased()
        return model.records.enumerated().reversed().compactMap { i, r in
            if !needle.isEmpty {
                let hay = [r.app.displayName, r.app.path ?? "", r.app.startedBy ?? "", r.app.worksFor ?? "", r.name ?? "", r.dst, r.verdict.policyName ?? ""]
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
                Table(rows) {
                    TableColumn("Time") { row in
                        Text(row.record.time, format: .dateTime.hour().minute().second())
                            .monospacedDigit()
                    }
                    .width(min: 70, ideal: 80, max: 100)
                    TableColumn("App") { row in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.record.app.shownName.isEmpty ? "Unknown" : row.record.app.shownName)
                            if let detail = row.record.app.shownDetail {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .help((([row.record.app.path ?? ""] + row.record.app.parents).joined(separator: "\nstarted by ")
                            + row.record.app.owners.map { "\nworking for \($0)" }.joined()))
                    }
                    TableColumn("Destination") { row in
                        Text(row.record.name ?? row.record.dst)
                            .help("\(row.record.network) \(row.record.dst)")
                    }
                    TableColumn("Went") { row in
                        Label(went(row.record), systemImage: symbol(row.record))
                    }
                    TableColumn("Policy") { row in
                        Text(row.record.verdict.policyName ?? "None")
                            .foregroundStyle(row.record.verdict.matched ? .primary : .secondary)
                    }
                }
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView(
                            "No Connections Yet", systemImage: "list.bullet.rectangle",
                            description: Text("New connections from this Mac appear here."))
                    }
                }
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $search, prompt: "App, site or policy")
    }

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
        if let error = r.error, !error.isEmpty { return "exclamationmark.triangle" }
        switch r.via {
        case "direct": return "arrow.right"
        case "block": return "nosign"
        default: return "lock.shield"
        }
    }
}
