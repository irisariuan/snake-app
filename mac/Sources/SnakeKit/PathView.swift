#if canImport(SwiftUI)
import SwiftUI

/// The way of a policy's, an exit's or a tunnel's connections, drawn from this device
/// to the last server: which servers are skipped, and why the others are
/// not. The same on the Mac and the iPhone; read again while it is open.
public struct PathSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.seenWindow) private var seen
    @State private var path: NetworkPath?
    @State private var complaint: String?
    private let shown: ShownPath
    private let device: String
    private let symbol: String
    private let load: @Sendable (PathOf) async throws -> NetworkPath

    /// `device`: the name of the one the connections begin at, `symbol` its picture.
    public init(_ shown: ShownPath, device: String, symbol: String, load: @escaping @Sendable (PathOf) async throws -> NetworkPath) {
        self.shown = shown
        self.device = device
        self.symbol = symbol
        self.load = load
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let path {
                    Section {
                        if !path.text.isEmpty { Text(said(path.text).escapingControls) }
                        if !path.hops.isEmpty { chain(path.hops) }
                    } footer: {
                        if !path.hops.isEmpty {
                            Text("The servers your connections pass, in order. With fast hop, Snake connects straight to the last one it can and skips those before it.")
                        }
                    }
                } else if complaint == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finding the path…").foregroundStyle(.secondary)
                    }
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(tr("Path of “\(shown.name)”"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .formStyle(.grouped)
            .frame(minWidth: 460, minHeight: 420)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: phase == .background) {
            // The first look is never skipped: a window can be shown before its phase is known.
            guard phase != .background || path == nil else { return }
            while !Task.isCancelled {
                do {
                    let now = try await load(shown.of)
                    guard !Task.isCancelled else { return }
                    if now != path { path = now }
                    complaint = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    complaint = error.localizedDescription
                }
                guard phase != .background else { return }
                await seen.pause(.seconds(5))
            }
        }
    }

    private func chain(_ hops: [NetworkPath.Hop]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PathRow(symbol: symbol, name: device, next: hops.first)
            ForEach(Array(hops.enumerated()), id: \.offset) { i, hop in
                PathRow(symbol: hop.symbol, name: hop.name.escapingControls, hop: hop, next: i + 1 < hops.count ? hops[i + 1] : nil)
            }
        }
        .padding(.vertical, 4)
    }
}

/// One step: its picture with the line to the next one, and what is known.
private struct PathRow: View {
    let symbol: String
    let name: String
    var hop: NetworkPath.Hop?
    let next: NetworkPath.Hop?

    /// Past the servers that are skipped, up to the one connected to.
    private var past: Bool { hop?.isSkipped == true || next?.isSkipped == true }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(hop?.isStraight == true ? AnyShapeStyle(.green) : hop?.isSkipped == true ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                    .frame(width: 30, height: 26)
                if next != nil {
                    DownLine()
                        .stroke(past ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: past ? [2, 6] : []))
                        .frame(width: 2)
                        .frame(minHeight: 18, maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(name).fontWeight(.medium).foregroundStyle(hop?.isSkipped == true ? .secondary : .primary)
                if let hop {
                    Text(hop.stateText).font(.callout).foregroundStyle(hop.isStraight ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    ForEach(Array(hop.saidNotes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 3)
            .padding(.bottom, next == nil ? 0 : 14)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct DownLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}
#endif
