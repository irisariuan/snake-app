import AppKit
import SnakeKit
import SwiftUI

/// On the page about the home device: this Mac keeps what Windows and Android
/// devices share and what is in iCloud the same (HomeLink).
struct HomeLinkSections: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let sync: PolicySync
    let link: HomeLink

    private enum Sheet: String, Identifiable {
        /// Pairs with another home device, takes the key, hands it over.
        case home, take, give
        var id: String { rawValue }
    }

    private enum Question { case instead(String), anew, end }

    @State private var sheet: Sheet?
    @State private var asking: Question?
    /// This Mac is becoming the link.
    @State private var working = false
    @State private var complaint: String?

    var body: some View {
        Section {
            if let v = link.view {
                if let why = v.fileError {
                    ServerWarning(text: shown(why))
                    Button("Disconnect…", role: .destructive) { asking = .end }
                } else {
                    toggle(v)
                    if !sync.isOn {
                        LabeledContent("First sync the policies of this Mac with iCloud.") {
                            Button("Open Settings…") { openSettings() }
                        }
                    }
                    if v.home.isEmpty { start } else { linked(v) }
                }
                if let complaint { ServerWarning(text: complaint) }
            } else if let why = link.unread {
                ServerWarning(text: shown(why))
            } else {
                ProgressView().controlSize(.small)
            }
        } header: {
            Text(verbatim: "iCloud")
        } footer: {
            Text("Several Macs can do this. Nothing is passed on while they all sleep or Snake is not open on them. Each gets the key for what your Windows and Android devices share. Tunnels saved in iCloud do not go to those devices.")
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .home: HomeLinkPairSheet(toTakeKey: false) { v in become { v } }
            case .take: HomeLinkPairSheet(toTakeKey: true) { v in
                link.line.took(v)
                again()
            }
            case .give: ServerPairSheet(to: .key)
            }
        }
        .confirmationDialog(question, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { q in
            switch q {
            case .instead(let other): Button("Use This Mac") { become(over: other) }
            case .anew: Button("Begin Anew", role: .destructive) {
                link.beginAnew()
                sync(now: true)
            }
            case .end: Button("Disconnect", role: .destructive) { end() }
            }
        } message: { q in
            switch q {
            case .instead(let other): Text("Do this if “\(other.escapingControls)” stays off. Policies that were removed lately can come back.")
            case .anew: Text("What this device has takes its place. Your other devices keep their policies, but they need the key of this device before they sync again.")
            case .end: Text("All your devices keep their policies. This Mac forgets the key, though. If no other device has it, what your Windows and Android devices share cannot be read any more.")
            }
        }
        if let notes = link.view?.notes, !notes.isEmpty {
            Section("Sync Notes") {
                ForEach(notes) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: n.text)
                        if let at = n.at {
                            Text(at, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Clear") {
                    change(tr("Clearing the notes"), { $0.notes = [] }) { try await $0.clearHomeLinkNotes() }
                }
            }
        }
    }

    private var question: String {
        switch asking {
        case .instead: tr("Let this Mac keep them the same?")
        case .anew: tr("Replace what your devices share?")
        case .end: tr("Stop keeping them the same?")
        case nil: ""
        }
    }

    private func toggle(_ v: HomeLinkView) -> some View {
        Toggle(isOn: Binding(get: { working || v.isLinked }, set: { on in
            guard !working else { return }
            complaint = nil
            if v.home.isEmpty {
                if on { become { [helper = model.helper, name = model.deviceName] in try await helper.linkHere(name: name) } }
                return
            }
            change(tr("Keeping iCloud and these devices the same"), { $0.on = on }) { try await $0.setHomeLink(on: on) }
            if on { again() }
        })) {
            Text("Keep iCloud and These Devices the Same")
            if v.home.isEmpty || v.here {
                Text("Your Mac, iPhone and iPad then have the same policies as your Windows and Android devices.")
            } else {
                Text("Through “\(v.home.escapingControls)”")
            }
        }
        // Without a home device of its own it has to pair with one first.
        .disabled(working || v.home.isEmpty && (!sync.isOn || model.syncHome?.on != true || model.status?.stopped == true))
    }

    /// There is no home device yet.
    @ViewBuilder private var start: some View {
        LabeledContent {
            Button("Pair with It…") { sheet = .home }.disabled(!sync.isOn || working)
        } label: {
            Text("Your devices sync through another computer?")
        }
    }

    @ViewBuilder private func linked(_ v: HomeLinkView) -> some View {
        if v.on, sync.isOn {
            LabeledContent("Last Sync") {
                if sync.busy || v.busy || working {
                    ProgressView().controlSize(.small)
                } else if let last = v.last {
                    Text(last, format: .dateTime.month().day().hour().minute())
                } else {
                    Text("Never")
                }
            }
            Button("Sync Now") { again(all: true) }.disabled(sync.busy || working)
            if v.need != .link, let why = v.problem { ServerWarning(text: shown(why)) }
            if let why = link.problem { ServerWarning(text: shown(why)) }
            if !working { help(v) }
        }
        if v.on, v.hasKey {
            LabeledContent {
                Button("Hand Over the Key…") { sheet = .give }
            } label: {
                Text("Another Windows or Android device")
                Text("First pair it with “\(v.home.escapingControls)”. Then it needs the key, with which it can read your policies.")
            }
        }
        if !v.here { HomeAddressRow(addr: v.addr ?? "") { new in
            change(tr("Changing the address of “\(v.home.escapingControls)”"), { $0.addr = new }) { try await $0.moveHomeLink(to: new) }
            again()
        }.id(v.addr) }
        Button("Disconnect…", role: .destructive) { asking = .end }.disabled(working)
    }

    /// What the person can do about a problem.
    @ViewBuilder private func help(_ v: HomeLinkView) -> some View {
        switch v.need {
        case .key:
            Text("Your devices share their policies locked, and this one does not have the key yet. On a device that syncs already, open Sync and choose “Add a device”. It then shows icons to enter here.")
            if let from = v.keyFrom, !from.isEmpty {
                LabeledContent("“\(from.escapingControls)” waits to hand over the key.") {
                    Button("Enter Its Icons…") { sheet = .take }
                }
            }
            Button("Begin Anew…") { asking = .anew }
        case .new:
            Button("Begin Anew…") { asking = .anew }
        case .pairing:
            Text("“\(v.home.escapingControls)” does not let this device in any more. Pair with it again to go on. For another home device, disconnect first.")
            Button("Pair Again…") {
                if v.here {
                    become { [helper = model.helper, name = model.deviceName] in try await helper.linkHere(name: name) }
                } else {
                    sheet = .home
                }
            }
        case .link:
            if let other = v.linkName, !other.isEmpty {
                LabeledContent {
                    Button("Use This Mac Instead…") { asking = .instead(other) }
                } label: {
                    Text("Waiting for “\(other.escapingControls)”")
                    Text("An older version of Snake changed what is in iCloud, and only “\(other.escapingControls)” can go on from there. Update Snake on all your Apple devices.")
                }
            } else {
                LabeledContent("No device keeps them the same now.") {
                    Button("Use This Mac") { become(over: "") }
                }
            }
        case nil: EmptyView()
        }
    }

    // MARK: What the buttons do

    /// This Mac gets a home device, and is its link then.
    private func become(_ connected: @escaping @Sendable () async throws -> HomeLinkView) {
        become(over: "", connected)
    }

    private func become(over other: String, _ connected: (@Sendable () async throws -> HomeLinkView)? = nil) {
        working = true
        complaint = nil
        Task {
            do {
                if let connected { link.line.took(try await connected()) }
                link.line.took(try await model.helper.takeHomeLink(over: other))
                again()
            } catch {
                complaint = shown(error.localizedDescription)
                await link.refresh()
            }
            working = false
        }
    }

    private func again(all: Bool = false) {
        link.retry()
        sync(now: all)
    }

    private func sync(now: Bool) {
        Task {
            await link.line.last?.value
            if now { await sync.syncNow() } else { await sync.sync() }
        }
    }

    private func end() {
        change(tr("Disconnecting"), { $0 = HomeLinkView() }) { try await $0.endHomeLink() }
    }

    /// Shown at once.
    private func change(_ what: String, _ edit: @escaping (inout HomeLinkView) -> Void, _ call: @escaping @Sendable (any HelperAPI) async throws -> HomeLinkView) {
        link.line.add(edit, send: { [helper = model.helper] in try await call(helper) }, refused: { [weak model] in model?.undone(what, $0, $1) })
    }

    private func shown(_ text: String) -> String { ServerView.sentence(text).escapingControls }
}

private struct HomeAddressRow: View {
    @State var addr: String
    let move: (String) -> Void
    @State private var was: String

    init(addr: String, move: @escaping (String) -> Void) {
        _addr = State(initialValue: addr)
        _was = State(initialValue: addr)
        self.move = move
    }

    private var new: String { addr.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack {
            TextField("Address of the Home Device", text: $addr, prompt: Text(verbatim: "192.168.1.20"))
                .autocorrectionDisabled()
                .onSubmit(use)
            if new != was { Button("Use This Address") { use() }.disabled(new.isEmpty) }
        }
    }

    private func use() {
        if !new.isEmpty, new != was { move(new) }
    }
}

/// Pairs this Mac with another home device, or takes the key from a device
/// that has it: the person enters the icons shown there.
struct HomeLinkPairSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let toTakeKey: Bool
    let done: (HomeLinkView) -> Void

    private enum Step: Equatable { case choose, connecting, icons(PairJoin), sent(PairJoin) }

    @State private var step = Step.choose
    @State private var entry = PairEntry()
    @State private var address = ""
    @State private var nearby: [PairServer] = []
    @State private var looking = false
    @State private var complaint: String?
    /// Outlives view updates: a pairing that is connected after the sheet
    /// closed is told no.
    @State private var attempts = Attempts()

    private final class Attempts {
        var current = 0
        var gone = false
    }

    private var join: PairJoin? {
        switch step {
        case .icons(let j), .sent(let j): j
        default: nil
        }
    }

    private var isSent: Bool { if case .sent = step { true } else { false } }

    var body: some View {
        NavigationStack {
            Group {
                if join != nil {
                    IconEntryView(prompt: toTakeKey
                        ? tr("Enter the icons that your other device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed.")
                        : tr("Enter the icons that the home device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed."),
                                  entry: $entry, action: toTakeKey ? tr("Take the Key") : tr("Pair"), sent: isSent ? tr("Checking…") : nil, send: send)
                } else {
                    Form {
                        if let complaint { Section { ServerWarning(text: complaint) } }
                        if step == .connecting {
                            Section {
                                HStack(spacing: 10) {
                                    ProgressView().controlSize(.small)
                                    Text("Connecting…")
                                }
                            }
                        } else if toTakeKey {
                            Section { Button("Try Again") { connect(nil) } }
                        } else {
                            choose
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle(toTakeKey ? tr("Take the Key") : tr("Pair with a Home Device"))
            .toolbar {
                // Once they are sent, the other side may have said yes.
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSent) }
            }
        }
        .frame(minWidth: join == nil ? 560 : 680, minHeight: join == nil ? 460 : 620)
        .task { if toTakeKey { connect(nil) } else { await look() } }
        .onDisappear {
            attempts.gone = true
            if case .icons(let j) = step { decline(j) }
        }
    }

    @ViewBuilder private var choose: some View {
        Section {
            if nearby.isEmpty {
                Text(looking ? tr("Looking on this network…") : tr("No home device is waiting on this network.")).foregroundStyle(.secondary)
            }
            ForEach(nearby) { home in
                Button { connect(home.addr) } label: {
                    HStack {
                        Label(home.name.escapingControls, systemImage: "desktopcomputer")
                        Spacer()
                        Text(verbatim: home.addr).font(.callout.monospaced()).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("Look Again", systemImage: "arrow.clockwise") { Task { await look() } }.disabled(looking)
        } header: {
            Text("Home Devices Waiting Nearby")
        } footer: {
            Text("On the home device, first let devices sync through it in Snake, and pair a device there. Both must be on the same network.")
        }
        Section("Or Enter Its Address") {
            HStack {
                TextField("Address", text: $address, prompt: Text(verbatim: "192.168.1.20"))
                    .font(.callout.monospaced())
                    .autocorrectionDisabled()
                    .onSubmit { if let target { connect(target) } }
                Button("Connect") { if let target { connect(target) } }.disabled(target == nil)
            }
        }
    }

    private var target: String? { Snakey.syncTarget(in: address) }

    private func look() async {
        looking = true
        defer { looking = false }
        do { nearby = try await model.helper.syncHomesNearby() } catch { complaint = shown(error) }
    }

    /// - Parameter place: nil: the device that waits to hand over its key.
    private func connect(_ place: String?) {
        complaint = nil
        step = .connecting
        attempts.current += 1
        let mine = attempts.current, box = attempts, helper = model.helper, name = model.deviceName
        Task {
            do {
                let j = try await helper.homeLinkPair(where: place, deviceName: name)
                guard !box.gone, box.current == mine, step == .connecting else { return decline(j) }
                entry = PairEntry()
                step = .icons(j)
            } catch {
                guard !box.gone, box.current == mine, step == .connecting else { return }
                step = .choose
                complaint = shown(error)
            }
        }
    }

    private func send() {
        guard case .icons(let j) = step else { return }
        step = .sent(j)
        let helper = model.helper, picks = entry.picks, key = toTakeKey
        Task {
            do {
                let v = try await helper.homeLinkPairAnswer(id: j.id, key: key, .entered(picks))
                dismiss()
                done(v)
            } catch {
                step = .choose
                complaint = shown(error)
            }
        }
    }

    private func decline(_ j: PairJoin) {
        let helper = model.helper, key = toTakeKey
        Task { _ = try? await helper.homeLinkPairAnswer(id: j.id, key: key, .stop) }
    }

    private func shown(_ error: Error) -> String { ServerView.sentence(error.localizedDescription).escapingControls }
}
