import AppKit
import SnakeKit
import SwiftUI

/// Makes a snakey tunnel by pairing with a server that waits for a device:
/// find it, enter the 5 icons on the server's screen.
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
                    IconEntryView(prompt: tr("Enter the five icons the \(other) shows, in the same order: first the color, then the icon. The same icon can come more than once."),
                                  entry: $entry, action: tr("Pair"), sent: step == .confirming(join) ? tr("Pairing…") : nil) {
                        answer(join, .entered(entry.picks))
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
            .navigationTitle(toManage ? tr("Pair a Device") : tr("Pair with a Snakey Server"))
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
        .frame(minWidth: entering == nil ? 560 : 680, minHeight: entering == nil ? 460 : 620)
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
                ? tr("On the other device, first open Devices in Snake (Computers in an older one), switch on that other devices may manage it, and pair a device there. A router does this on its Snake page. On Linux: “snake control on”, then “snake control pair”.")
                : tr("On the server, start pairing first: “Pair a device” on the router’s Snakey server, or “snakey device pair” on a computer."))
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
            Text(tr("Compare all seven, in this order, with the \(other)’s screen. If any differ, someone may be in between: tap They Differ and nothing is shared.") + "\n\n" + tr("One side has an older version, or the connection was cut once, so the icons are compared and not entered. If the \(other) shows icons to enter, first choose there to compare them instead."))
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
                    PairingIconRow(icons: row.map { PairJoin.Icon(n: $0, name: PairingIcon.all[$0].name) })
                        .frame(width: 400)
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
