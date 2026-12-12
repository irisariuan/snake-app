import SnakeMobile
import SwiftUI

struct ActivityView: View {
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
