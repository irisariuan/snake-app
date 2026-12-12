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
                // A list, not a Table: a Table row keeps one height and
                // clips taller content (a long failure, an app with its
                // detail line), while a list row grows to fit.
                List {
                    Section {
                        ForEach(rows) { row in
                            ActivityRow(record: row.record, went: went(row.record), symbol: symbol(row.record))
                        }
                    } header: {
                        ActivityColumns {
                            Text("Time").frame(width: 70, alignment: .leading)
                            Text("App").cell()
                            Text("Destination").cell()
                            Text("Went").cell()
                            Text("Policy").cell()
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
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

/// The columns of the Activity list: fixed widths for the time, shares of
/// the rest for the others. Each cell wraps, so the row is as tall as its
/// tallest cell.
private struct ActivityColumns<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12) {
            GridRow { content }
        }
    }
}

private struct ActivityRow: View {
    let record: FlowRecord
    let went: String
    let symbol: String

    var body: some View {
        ActivityColumns {
            Text(record.time, format: .dateTime.hour().minute().second())
                .monospacedDigit()
                .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.app.shownName.isEmpty ? "Unknown" : record.app.shownName)
                if let detail = record.app.shownDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .cell()
            .help((([record.app.path ?? ""] + record.app.parents).joined(separator: "\nstarted by ")
                + record.app.owners.map { "\nworking for \($0)" }.joined()))
            Text(record.name ?? record.dst)
                .cell()
                .help("\(record.network) \(record.dst)")
            Label(went, systemImage: symbol)
                .cell()
            Text(record.verdict.policyName ?? "None")
                .foregroundStyle(record.verdict.matched ? .primary : .secondary)
                .cell()
        }
        .textSelection(.enabled)
    }
}

extension View {
    /// A column that shares the width and wraps its text instead of cutting it.
    fileprivate func cell() -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
