import AppKit
import SnakeKit
import SwiftUI

extension PairingIcon {
    /// The icon at a size in points, as a template image: SwiftUI paints it
    /// in the foreground colour, like the protocol icons.
    func image(size: CGFloat = 32) -> Image {
        let scale = size / 32
        let parts = shapes.map { ($0.paint, $0.steps) }
        return Image(size: CGSize(width: size, height: size), label: Text(name)) { context in
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            for (paint, steps) in parts {
                var path = Path()
                for step in steps {
                    switch step {
                    case let .move(x, y): path.move(to: p(x, y))
                    case let .line(x, y): path.addLine(to: p(x, y))
                    case let .quad(cx, cy, x, y): path.addQuadCurve(to: p(x, y), control: p(cx, cy))
                    case let .cubic(ax, ay, bx, by, x, y): path.addCurve(to: p(x, y), control1: p(ax, ay), control2: p(bx, by))
                    case .close: path.closeSubpath()
                    }
                }
                switch paint {
                case .evenOdd: context.fill(path, with: .color(.black), style: FillStyle(eoFill: true))
                case .nonZero: context.fill(path, with: .color(.black))
                case .stroke(let width):
                    context.stroke(path, with: .color(.black),
                                   style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .renderingMode(.template)
    }
}

/// The 7 icons of a pairing, in order, with their names under them.
struct PairingIconRow: View {
    let icons: [PairJoin.Icon]
    var size: CGFloat = 40

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(icons.enumerated()), id: \.offset) { _, icon in
                VStack(spacing: 4) {
                    if let drawn = PairingIcon.number(icon.n) {
                        drawn.image(size: size)
                    } else {
                        Image(systemName: "questionmark.square.dashed").font(.system(size: size * 0.8))
                    }
                    Text(icon.name)
                        .font(.caption)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .frame(width: size + 28)
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(icons.map(\.name).joined(separator: ", "))
    }
}

/// Makes a snakey tunnel by pairing with a server that waits for a device:
/// find it, compare 7 icons with the server's screen, tap They Match.
struct SnakeyPairSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Connect to this address at once (pictures in CI).
    var connectAtOnce: String? = nil
    /// Called with the tunnel once it is saved.
    let added: (Tunnel) -> Void
    /// "Other ways": the invite sheet.
    let otherWay: () -> Void

    private enum Step: Equatable {
        case choose
        case connecting(String)
        case icons(PairJoin)
        /// The person said they match; waiting for the server's side.
        case confirming(PairJoin)
    }

    @State private var step = Step.choose
    @State private var name = "Snakey"
    @State private var device = Host.current().localizedName ?? "Mac"
    @State private var address = ""
    @State private var nearby: [PairServer] = []
    @State private var looking = false
    @State private var complaint: String?
    @State private var done = false
    /// Outlives view updates: a join that comes back after the person moved
    /// on (cancelled, closed the sheet, connected elsewhere) is told no, so
    /// the server is not left holding its one connection.
    @State private var attempts = Attempts()

    final class Attempts {
        var current = 0
        var gone = false
    }

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .choose:
                    chooseSections
                case .connecting(let where_):
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Connecting to \(where_)…")
                        }
                    } footer: {
                        Text("The icons show up here in a moment.")
                    }
                case .icons(let join):
                    iconsSection(join, answered: false)
                case .confirming(let join):
                    iconsSection(join, answered: true)
                }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Pair with a Snakey Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // While confirming, the server may already have added
                    // this device: the tunnel is saved when it answers.
                    Button("Cancel") { cancel() }
                        .disabled(isConfirming)
                }
                if step == .choose {
                    ToolbarItem(placement: .automatic) {
                        Button("Other Ways…") {
                            dismiss()
                            otherWay()
                        }
                        .help("Paste the server’s invite line instead")
                    }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 460)
        .task { await look() }
        .task {
            if let connectAtOnce { connect(connectAtOnce) }
        }
        .onDisappear {
            attempts.gone = true
            // Closed while the server waits for an answer: tell it no.
            if !done, case .icons(let join) = step {
                let helper = model.helper
                Task { _ = try? await helper.pairAnswer(id: join.id, match: false) }
            }
        }
    }

    @ViewBuilder private var chooseSections: some View {
        Section {
            if nearby.isEmpty {
                if looking {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Looking on this network…").foregroundStyle(.secondary)
                    }
                } else {
                    Text("No server is waiting on this network.").foregroundStyle(.secondary)
                }
            }
            ForEach(nearby) { server in
                Button {
                    connect(server.addr)
                } label: {
                    HStack {
                        Label(server.name, systemImage: "server.rack")
                        Spacer()
                        Text(server.addr).font(.callout.monospaced()).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!namesOK)
            }
            Button("Look Again", systemImage: "arrow.clockwise") { Task { await look() } }
                .disabled(looking)
        } header: {
            Text("Servers Waiting Nearby")
        } footer: {
            Text("On the server, start pairing first: “Pair a device” on the router’s snakey server, or “snakey device pair” on a computer.")
        }
        Section {
            HStack {
                TextField("Address", text: $address, prompt: Text("example.com or 203.0.113.7"))
                    .font(.callout.monospaced())
                    .onSubmit { connectTyped() }
                Button("Paste", systemImage: "doc.on.clipboard") {
                    address = NSPasteboard.general.string(forType: .string) ?? address
                }
                .labelStyle(.iconOnly)
                .help("Paste")
                Button("Connect") { connectTyped() }
                    .disabled(Snakey.pairTarget(in: address) == nil || !namesOK)
            }
        } header: {
            Text("Or Enter Its Address")
        } footer: {
            Text("Away from the server’s network: its public address or name. The server shows it under its QR code; a “snakey-pair:” line works too.")
        }
        Section {
            TextField("Tunnel Name", text: $name)
            TextField("This Device’s Name", text: $device)
        } footer: {
            Text("The helper makes a new key for this device. The key stays on this Mac; the server gets only its public part, after both sides say the icons match.")
        }
    }

    @ViewBuilder private func iconsSection(_ join: PairJoin, answered: Bool) -> some View {
        Section {
            PairingIconRow(icons: join.icons)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            if answered {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("They match here. Waiting for the server’s side…")
                }
            } else {
                HStack {
                    Button("They Differ", role: .destructive) { answer(join, match: false) }
                    Spacer()
                    Button("They Match") { answer(join, match: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        } header: {
            Text("Do these match the server’s icons?")
        } footer: {
            Text("Compare all seven, in this order, with the server’s screen. If any differ, someone may be in between: tap They Differ and nothing is shared.")
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isConfirming: Bool {
        if case .confirming = step { return true }
        return false
    }

    private var namesOK: Bool { !trimmed(name).isEmpty && !trimmed(device).isEmpty }

    private func look() async {
        looking = true
        defer { looking = false }
        do {
            nearby = try await model.helper.pairNearby()
        } catch {
            complaint = error.localizedDescription
        }
    }

    private func connectTyped() {
        guard let target = Snakey.pairTarget(in: address), namesOK else { return }
        connect(target)
    }

    private func connect(_ target: String) {
        // At once: the sheet moves on; it comes back with a message if this fails.
        complaint = nil
        step = .connecting(target.hasPrefix(Snakey.pairPrefix) ? "the server" : target)
        let who = trimmed(device)
        attempts.current += 1
        let mine = self.attempts.current, attempts = self.attempts, helper = model.helper
        Task {
            do {
                let join = try await helper.pairJoin(where: target, deviceName: who)
                guard !attempts.gone, attempts.current == mine, case .connecting = step else {
                    // Nobody looks at these icons any more.
                    _ = try? await helper.pairAnswer(id: join.id, match: false)
                    return
                }
                step = .icons(join)
            } catch {
                guard !attempts.gone, attempts.current == mine, case .connecting = step else { return }
                step = .choose
                complaint = "Could not pair: \(error.localizedDescription)"
            }
        }
    }

    private func answer(_ join: PairJoin, match: Bool) {
        if !match {
            // At once: nothing is shared, back to the start.
            step = .choose
            complaint = "Stopped: the icons differed, so nothing was shared. Start pairing again on the server."
            Task { _ = try? await model.helper.pairAnswer(id: join.id, match: false) }
            return
        }
        step = .confirming(join)
        Task {
            do {
                let result = try await model.helper.pairAnswer(id: join.id, match: true)
                guard let made = result.made else {
                    step = .choose
                    complaint = "Not paired: \(result.error ?? "the server did not answer")."
                    return
                }
                var c = model.config
                let tunnel = c.addSnakey(name: trimmed(name), made: made)
                if let refused = await model.save(c) {
                    step = .choose
                    complaint = refused
                    return
                }
                done = true
                added(tunnel)
                dismiss()
            } catch {
                step = .choose
                complaint = "Not paired: \(error.localizedDescription)"
            }
        }
    }

    private func cancel() {
        attempts.gone = true
        if case .icons(let join) = step {
            done = true
            Task { _ = try? await model.helper.pairAnswer(id: join.id, match: false) }
        }
        dismiss()
    }
}

/// SNAKE_TEST_PAIRING=<file.png>: all 64 pairing icons as the app draws
/// them, light and dark, for a picture in CI.
enum PairingSheetPicture {
    @MainActor static func write(to path: String) {
        func half(_ scheme: ColorScheme) -> some View {
            let rows = stride(from: 0, to: PairingIcon.all.count, by: 8).map { Array($0..<min($0 + 8, PairingIcon.all.count)) }
            return VStack(alignment: .leading, spacing: 10) {
                ForEach(rows, id: \.self) { row in
                    PairingIconRow(icons: row.map { PairJoin.Icon(n: $0, name: "\($0) \(PairingIcon.all[$0].name)") }, size: 28)
                }
            }
            .padding(16)
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
            .environment(\.colorScheme, scheme)
        }
        let renderer = ImageRenderer(content: HStack(spacing: 0) { half(.light); half(.dark) })
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
