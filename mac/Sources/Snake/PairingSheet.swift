import Accessibility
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

/// The 7 icons a server shows, in order, with their names under them.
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

/// Takes the seven icons the other side shows: all 64 to tap, and below
/// them, always in sight, the ones tapped so far.
struct PairingEntryView: View {
    /// "server" or "computer".
    let other: String
    @Binding var entry: PairEntry
    /// Sent; waiting for the other side.
    let sent: Bool
    let send: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tap the seven icons the \(other) shows, in the same order. The same icon can come more than once.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 4, alignment: .top)], spacing: 6) {
                    ForEach(PairingIcon.all.indices, id: \.self) { n in
                        Button {
                            entry.add(n)
                            AccessibilityNotification.Announcement("\(PairingIcon.all[n].name). " + tr("Entered \(entry.numbers.count) of \(PairEntry.count)")).post()
                        } label: {
                            VStack(spacing: 3) {
                                PairingIcon.all[n].image(size: 28)
                                Text(PairingIcon.all[n].name)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PairingIcon.all[n].name)
                    }
                }
                .disabled(sent || entry.isFull)
                .opacity(sent || entry.isFull ? 0.5 : 1)
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    private var bar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<PairEntry.count, id: \.self) { i in
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(i == entry.numbers.count ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                          lineWidth: i == entry.numbers.count ? 2 : 1)
                        if entry.numbers.indices.contains(i), let icon = PairingIcon.number(entry.numbers[i]) {
                            icon.image(size: 28)
                        } else {
                            Text("\(i + 1)").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: 46)
                    .frame(height: 42)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Entered \(entry.numbers.count) of \(PairEntry.count)")
            .accessibilityValue(entry.numbers.compactMap { PairingIcon.number($0)?.name }.joined(separator: ", "))
            HStack {
                if sent {
                    ProgressView().controlSize(.small)
                    Text("Pairing…")
                    Spacer()
                } else {
                    Button("Undo", systemImage: "delete.backward") { entry.undo() }
                        .disabled(entry.numbers.isEmpty)
                        .keyboardShortcut(.delete, modifiers: [])
                    Spacer()
                    Button("Pair") { send() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!entry.isFull)
                }
            }
            .frame(minHeight: 24)
        }
        .padding()
        .background(.bar)
    }
}

/// Makes a snakey tunnel by pairing with a server that waits for a device:
/// find it, enter the 7 icons on the server's screen.
struct SnakeyPairSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Connect to this address at once (pictures in CI).
    var connectAtOnce: String? = nil
    /// Called with the tunnel once it is saved.
    var added: (Tunnel) -> Void = { _ in }
    /// "Other ways": the invite sheet.
    var otherWay: () -> Void = {}
    /// Pair with a computer to manage it, instead of a server for a tunnel.
    var toManage = false

    private enum Step: Equatable {
        case choose
        case connecting(String)
        /// The person enters the icons, or compares them (PairJoin.enter).
        case icons(PairJoin)
        /// The person has answered; waiting for the server's side.
        case confirming(PairJoin)
    }

    @State private var step = Step.choose
    @State private var entry = PairEntry()
    @State private var name = "Snakey"
    /// nil: its own name.
    @State private var typedDevice: String?
    @State private var address = ""
    @State private var nearby: [PairServer] = []
    @State private var looking = false
    @State private var complaint: String?
    @State private var done = false
    /// Off once the sheet is closed: a refused save then becomes an alert.
    @State private var shown = SheetShown()
    private var device: String { typedDevice ?? model.deviceName }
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
            Group {
                if let join = entering {
                    PairingEntryView(other: other, entry: $entry, sent: step == .confirming(join)) {
                        answer(join, .icons(entry.numbers))
                    }
                } else {
                    Form {
                        // First, so that it is in sight.
                        if let complaint {
                            Section {
                                Label(complaint, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.red)
                            }
                        }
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
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle(toManage ? tr("Add a Computer") : tr("Pair with a Snakey Server"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Once the icons are sent, the server may already have
                    // added this device: its answer is saved. An older
                    // server may take minutes to answer.
                    Button("Cancel") { cancel() }
                        .disabled(isSent)
                }
                if step == .choose, !toManage {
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
        .frame(minWidth: 560, minHeight: entering == nil ? 460 : 640)
        .task { await look() }
        .task {
            if let connectAtOnce { connect(connectAtOnce) }
        }
        .onDisappear {
            shown.isShown = false
            attempts.gone = true
            // Closed while the server waits for an answer: tell it no.
            if !done, case .icons(let join) = step {
                decline(join)
            }
        }
    }

    /// The pairing whose icons the person enters.
    private var entering: PairJoin? {
        switch step {
        case .icons(let join), .confirming(let join): join.enter ? join : nil
        default: nil
        }
    }

    @ViewBuilder private var chooseSections: some View {
        Section {
            if nearby.isEmpty {
                if looking {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(model.computer == nil ? tr("Looking on this network…") : tr("Looking on the network of \(model.here)…")).foregroundStyle(.secondary)
                    }
                } else {
                    Text(toManage ? tr("No computer is waiting on this network.") : (model.computer == nil ? tr("No server is waiting on this network.") : tr("No server is waiting on the network of \(model.here)."))).foregroundStyle(.secondary)
                }
            }
            ForEach(nearby) { server in
                Button {
                    connect(server.addr)
                } label: {
                    HStack {
                        Label(server.name, systemImage: toManage ? "desktopcomputer" : "server.rack")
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
            Text(toManage ? tr("Computers Waiting Nearby") : tr("Servers Waiting Nearby"))
        } footer: {
            Text(toManage
                ? tr("On the other computer, first open Computers in Snake, switch on Let Other Devices Manage and choose Pair a Device. On Linux: “snake control on”, then “snake control pair”.")
                : tr("On the server, start pairing first: “Pair a device” on the router’s snakey server, or “snakey device pair” on a computer."))
        }
        Section {
            HStack {
                TextField("Address", text: $address, prompt: Text(toManage ? "192.168.1.20" : tr("example.com or 203.0.113.7")))
                    .font(.callout.monospaced())
                    .onSubmit { connectTyped() }
                Button("Paste", systemImage: "doc.on.clipboard") {
                    address = NSPasteboard.general.string(forType: .string) ?? address
                }
                .labelStyle(.iconOnly)
                .help("Paste")
                Button("Connect") { connectTyped() }
                    .disabled(target == nil || !namesOK)
            }
        } header: {
            Text("Or Enter Its Address")
        } footer: {
            Text(toManage
                ? tr("The other computer shows it under its QR code. Both must be on the same network.")
                : tr("Away from the server’s network: its public address or name. The server shows it under its QR code; a “snakey-pair:” line works too."))
        }
        Section {
            if !toManage { TextField("Tunnel Name", text: $name) }
            TextField(model.computer == nil ? tr("This Device’s Name") : tr("Name of \(model.here)"), text: Binding(get: { device }, set: { typedDevice = $0 }))
        } footer: {
            Text("The helper makes a new key for this device. The key stays on \(model.here); the \(other) gets only its public part, once the icons are right.")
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
                    Text("They match here. Waiting for the \(other)’s side…")
                }
            } else {
                HStack {
                    Button("They Differ", role: .destructive) { answer(join, .stop) }
                    Spacer()
                    Button("They Match") { answer(join, .match) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        } header: {
            Text("Do these match the \(other)’s icons?")
        } footer: {
            Text(tr("Compare all seven, in this order, with the \(other)’s screen. If any differ, someone may be in between: tap They Differ and nothing is shared.") + "\n\n" + tr("One side runs an older version, so the icons are compared and not entered. If the \(other) shows icons to enter, first choose there to compare them instead."))
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The entered icons are on their way.
    private var isSent: Bool {
        if case .confirming(let join) = step { return join.enter }
        return false
    }

    private var namesOK: Bool { (toManage || !trimmed(name).isEmpty) && !trimmed(device).isEmpty }

    private var other: String { toManage ? tr("computer") : tr("server") }
    private var target: String? { toManage ? Snakey.controlTarget(in: address) : Snakey.pairTarget(in: address) }

    private func look() async {
        looking = true
        defer { looking = false }
        do {
            nearby = try await toManage ? model.helper.computersNearby() : model.helper.pairNearby()
        } catch {
            complaint = error.localizedDescription
        }
    }

    private func connectTyped() {
        guard let target, namesOK else { return }
        connect(target)
    }

    private func connect(_ target: String) {
        // At once: the sheet moves on; it comes back with a message if this fails.
        complaint = nil
        step = .connecting(target.hasPrefix(Snakey.pairPrefix) || target.hasPrefix(Snakey.controlPrefix) ? tr("the \(other)") : target)
        let who = trimmed(device)
        attempts.current += 1
        let mine = attempts.current, box = attempts, helper = model.helper, toManage = toManage
        Task {
            do {
                let join = try await toManage ? helper.computerPair(where: target, deviceName: who) : helper.pairJoin(where: target, deviceName: who)
                guard !box.gone, box.current == mine, case .connecting = step else {
                    // Nobody looks at these icons any more.
                    decline(join)
                    return
                }
                entry = PairEntry()
                step = .icons(join)
            } catch {
                guard !box.gone, box.current == mine, case .connecting = step else { return }
                step = .choose
                complaint = tr("Could not pair: \(error.localizedDescription)")
            }
        }
    }

    private func answer(_ join: PairJoin, _ answer: PairAnswer) {
        if answer == .stop {
            // At once: nothing is shared, back to the start.
            step = .choose
            complaint = tr("Stopped: the icons differed, so nothing was shared. Start pairing again on the \(other).")
            decline(join)
            return
        }
        step = .confirming(join)
        Task {
            do {
                if toManage {
                    let result = try await model.helper.computerPairAnswer(id: join.id, answer)
                    guard let made = result.computer else {
                        step = .choose
                        complaint = tr("Not paired: \(result.error.map(said) ?? tr("the computer did not answer")).")
                        return
                    }
                    done = true
                    model.added(made)
                    dismiss()
                    return
                }
                let result = try await model.helper.pairAnswer(id: join.id, answer)
                guard let made = result.made else {
                    step = .choose
                    complaint = tr("Not paired: \(result.error.map(said) ?? tr("the server did not answer")).")
                    return
                }
                var c = model.config
                let tunnel = c.addSnakey(name: trimmed(name), made: made)
                if let refused = await model.save(c, sheet: tr("Adding the paired tunnel"), shown: shown) {
                    step = .choose
                    complaint = refused
                    return
                }
                done = true
                added(tunnel)
                dismiss()
            } catch {
                step = .choose
                complaint = tr("Not paired: \(error.localizedDescription)")
            }
        }
    }

    /// Tells the other side no: nothing is shared.
    private func decline(_ join: PairJoin) {
        let helper = model.helper, toManage = toManage
        Task {
            if toManage {
                _ = try? await helper.computerPairAnswer(id: join.id, .stop)
            } else {
                _ = try? await helper.pairAnswer(id: join.id, .stop)
            }
        }
    }

    private func cancel() {
        attempts.gone = true
        if case .icons(let join) = step {
            done = true
            decline(join)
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
