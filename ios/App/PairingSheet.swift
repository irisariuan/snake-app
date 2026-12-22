import Accessibility
import AVFoundation
import SnakeMobile
import SwiftUI
import Vision
import VisionKit

// Pairing with a snakey server by icons, as on the Mac
// (mac/Sources/Snake/PairingSheet.swift): find the waiting server and tap
// the 7 of the person's 64 icons on its screen. The core does the
// handshake; the app takes the icons and adds the tunnel, as after an
// invite.

extension PairingIcon {
    /// The icon at a size in points, as a template image: SwiftUI paints
    /// it in the foreground colour (same drawing code as the Mac app).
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

/// The 7 icons a server shows, in reading order (4 on the first line, 3 on
/// the second on a phone), each with its name under it.
struct PairingIconGrid: View {
    let icons: [PairJoin.Icon]
    var size: CGFloat = 44

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: size + 30), spacing: 8, alignment: .top)]
        LazyVGrid(columns: columns, alignment: .center, spacing: 14) {
            ForEach(Array(icons.enumerated()), id: \.offset) { i, icon in
                VStack(spacing: 4) {
                    if let drawn = PairingIcon.number(icon.n) {
                        drawn.image(size: size)
                    } else {
                        Image(systemName: "questionmark.square.dashed").font(.system(size: size * 0.8))
                    }
                    Text("\(i + 1). \(icon.name)")
                        .font(.caption)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(.primary)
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 4, alignment: .top)], spacing: 6) {
                    ForEach(PairingIcon.all.indices, id: \.self) { n in
                        Button {
                            entry.add(n)
                            AccessibilityNotification.Announcement("\(PairingIcon.all[n].name). " + tr("Entered \(entry.numbers.count) of \(PairEntry.count)")).post()
                        } label: {
                            VStack(spacing: 3) {
                                PairingIcon.all[n].image(size: 30)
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
                            icon.image(size: 30)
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
                    ProgressView()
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
            .frame(minHeight: 34)
        }
        .padding()
        .background(.bar)
    }
}

/// Makes a snakey tunnel by pairing with a server that waits for a device.
struct SnakeyPairSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Connect to this address at once (pictures in CI).
    var connectAtOnce: String? = nil
    /// Called with the tunnel once it is saved.
    var added: (Tunnel) -> Void = { _ in }
    /// "Other Ways": the invite sheet.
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
    /// nil: the device's own name.
    @State private var typedDevice: String?
    private var device: String { typedDevice ?? model.computer?.name ?? UIDevice.current.name }
    @State private var address = ""
    @State private var nearby: [PairServer] = []
    @State private var looking = false
    @State private var scanning = false
    @State private var complaint: String?
    @State private var done = false
    /// Outlives the sheet: a join that comes back after the person moved
    /// on (cancelled, closed the sheet, connected elsewhere) is told no,
    /// so the server is not left holding its one chance.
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
                                    ProgressView()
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
                }
            }
            .navigationTitle(toManage ? tr("Add a Computer") : tr("Pair with a Server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // While confirming, the server may already have added
                    // this device: the tunnel is saved when it answers.
                    Button("Cancel") { cancel() }
                        .disabled(isConfirming)
                }
                if step == .choose, !toManage {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Other Ways") {
                            dismiss()
                            otherWay()
                        }
                    }
                }
            }
            .sheet(isPresented: $scanning) {
                QRScanSheet { text in
                    scanning = false
                    if let target = target(in: text), target.hasPrefix(toManage ? Snakey.controlPrefix : Snakey.pairPrefix) {
                        connect(target)
                    } else {
                        complaint = toManage ? tr("That QR code is not the code of a computer waiting under Computers.") : tr("That QR code is not a snakey server’s pairing code.")
                    }
                }
            }
        }
        .interactiveDismissDisabled(step != .choose)
        .holdsNotices()
        .task { await look() }
        .task {
            if let connectAtOnce { connect(connectAtOnce) }
        }
        .onDisappear {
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
                        ProgressView()
                        Text("Looking on this network…").foregroundStyle(.secondary)
                    }
                } else {
                    Text("No \(other) is waiting on this network.").foregroundStyle(.secondary)
                }
            }
            ForEach(nearby) { server in
                Button {
                    connect(server.addr)
                } label: {
                    LabeledContent {
                        Text(server.addr).font(.footnote.monospaced())
                    } label: {
                        Label(server.name, systemImage: toManage ? "desktopcomputer" : "server.rack")
                    }
                }
                .disabled(!namesOK)
            }
            Button("Look Again", systemImage: "arrow.clockwise") { Task { await look() } }
                .disabled(looking)
        } header: {
            Text(toManage ? tr("Computers Waiting Nearby") : tr("Servers Waiting Nearby"))
        } footer: {
            Text(toManage
                ? tr("On the computer, first open Computers in Snake, switch on that other devices may manage it and choose Pair a Device. On Linux: “snake control on”, then “snake control pair”.")
                : tr("On the server, start pairing first: “Pair a device” on the router’s snakey server, or “snakey device pair” on a computer."))
        }
        Section {
            Button("Scan the \(toManage ? tr("Computer") : tr("Server"))’s QR Code", systemImage: "qrcode.viewfinder") { scanning = true }
                .disabled(!QRScanSheet.canScan || !namesOK)
        } footer: {
            if !QRScanSheet.canScan {
                Text("This \(deviceName) cannot scan codes (it needs an A12 chip or later and a camera).")
            }
        }
        Section {
            TextField("Address", text: $address, prompt: Text(toManage ? "192.168.1.20" : tr("example.com or 203.0.113.7")))
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { connectTyped() }
            PasteButton(payloadType: String.self) { strings in
                if let first = strings.first { address = first }
            }
            Button("Connect") { connectTyped() }
                .disabled(target(in: address) == nil || !namesOK)
        } header: {
            Text("Or Enter Its Address")
        } footer: {
            Text(toManage
                ? tr("The computer shows it under its QR code. Both must be on the same network.")
                : tr("Away from the server’s network: its public address or name. The server shows it under its QR code; a “snakey-pair:” line works too."))
        }
        Section {
            if !toManage { TextField("Tunnel Name", text: $name) }
            TextField(model.computer == nil ? tr("This Device’s Name") : tr("Name of \(model.here)"), text: Binding(get: { device }, set: { typedDevice = $0 }))
        } footer: {
            Text("Snake makes a new key for \(model.here). The key stays there; the \(other) gets only its public part, once the icons are right.")
        }
    }

    @ViewBuilder private func iconsSection(_ join: PairJoin, answered: Bool) -> some View {
        Section {
            PairingIconGrid(icons: join.icons)
                .padding(.vertical, 8)
            if answered {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("They match here. Waiting for the \(other)’s side…")
                }
            } else {
                Button("They Match") { answer(join, .match) }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                Button("They Differ", role: .destructive) { answer(join, .stop) }
                    .frame(maxWidth: .infinity)
            }
        } header: {
            Text("Do These Match the \(toManage ? tr("Computer") : tr("Server"))’s Icons?")
        } footer: {
            Text(tr("Compare all seven, in this order, with the \(other)’s screen. If any differ, someone may be in between: tap They Differ and nothing is shared.") + "\n\n" + tr("One side runs an older version, so the icons are compared and not entered. If the \(other) shows icons to enter, first choose there to compare them instead."))
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isConfirming: Bool {
        if case .confirming = step { return true }
        return false
    }

    private var namesOK: Bool { (toManage || !trimmed(name).isEmpty) && !trimmed(device).isEmpty }

    private var other: String { toManage ? tr("computer") : tr("server") }

    private func target(in text: String) -> String? {
        toManage ? Snakey.controlTarget(in: text) : Snakey.pairTarget(in: text)
    }

    private func look() async {
        looking = true
        defer { looking = false }
        do {
            nearby = try await toManage ? model.helper.computersNearby() : model.helper.pairNearby()
        } catch {
            if step == .choose { complaint = model.reason(error) }
        }
    }

    private func connectTyped() {
        guard let target = target(in: address), namesOK else { return }
        connect(target)
    }

    private func connect(_ target: String) {
        // At once: the sheet moves on; it comes back with a message if this fails.
        complaint = nil
        step = .connecting(target.hasPrefix(Snakey.pairPrefix) || target.hasPrefix(Snakey.controlPrefix) ? tr("the \(other)") : target)
        let who = trimmed(device)
        attempts.current += 1
        let mine = self.attempts.current, attempts = self.attempts, helper = model.helper, toManage = toManage
        Task {
            do {
                let join = try await toManage ? helper.computerPair(where: target, deviceName: who) : helper.pairJoin(where: target, deviceName: who)
                guard !attempts.gone, attempts.current == mine, case .connecting = step else {
                    // Nobody looks at these icons any more.
                    decline(join)
                    return
                }
                entry = PairEntry()
                step = .icons(join)
            } catch {
                guard !attempts.gone, attempts.current == mine, case .connecting = step else { return }
                step = .choose
                complaint = tr("Could not pair: \(model.reason(error))")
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
            // The server may add this device at once: leaving the app must
            // not lose what it answers.
            let time = BackgroundTime(for: "Pair with a computer")
            defer { time.end() }
            do {
                if toManage {
                    let result = try await model.helper.computerPairAnswer(id: join.id, answer)
                    guard let made = result.computer else {
                        step = .choose
                        complaint = tr("Not paired: \(result.error.map(said) ?? tr("the computer did not answer")).")
                        return
                    }
                    done = true
                    model.computers.added(made)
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
                complaint = tr("Not paired: \(model.reason(error))")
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

/// Scans a QR code with VisionKit's data scanner (iOS 16+, A12 or later;
/// needs NSCameraUsageDescription) and hands over the first code's text.
struct QRScanSheet: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var available = DataScannerViewController.isAvailable
    @State private var asked = false

    /// isSupported: the chip can; isAvailable: the camera is allowed too.
    @MainActor static var canScan: Bool { DataScannerViewController.isSupported }

    var body: some View {
        NavigationStack {
            Group {
                if available {
                    Scanner(found: found)
                        .ignoresSafeArea()
                } else if !asked {
                    ProgressView()
                } else {
                    ContentUnavailableView("Camera Not Allowed", systemImage: "camera",
                                           description: Text("Allow the camera for Snake in Settings > Apps > Snake, or enter the address."))
                }
            }
            .task {
                // isAvailable stays false until the person allows the
                // camera: ask first (the system shows its prompt once).
                if !available, AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                }
                available = DataScannerViewController.isAvailable
                asked = true
            }
            .navigationTitle("Scan the QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private struct Scanner: UIViewControllerRepresentable {
        let found: (String) -> Void

        func makeCoordinator() -> Coordinator { Coordinator(found: found) }

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               qualityLevel: .balanced,
                                               recognizesMultipleItems: false,
                                               isHighFrameRateTrackingEnabled: false,
                                               isGuidanceEnabled: true,
                                               isHighlightingEnabled: true)
            vc.delegate = context.coordinator
            try? vc.startScanning()
            return vc
        }

        func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

        final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            let found: (String) -> Void
            var done = false
            init(found: @escaping (String) -> Void) { self.found = found }

            func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
                for item in addedItems {
                    if !done, case .barcode(let code) = item, let text = code.payloadStringValue {
                        done = true
                        dataScanner.stopScanning()
                        found(text)
                        return
                    }
                }
            }
        }
    }
}
