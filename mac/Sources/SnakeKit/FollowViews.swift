#if canImport(SwiftUI)
import SwiftUI

// Following a router, the same on the Mac and the iPhone (Follow.swift).

/// The app's model, as far as these views need it.
@MainActor
public protocol FollowHost: AnyObject {
    var status: HelperStatus? { get }
    var config: ClientConfig { get }
    var helper: any HelperAPI { get }
    /// The policies through iCloud. nil: not this model's.
    var sync: PolicySync? { get }
    /// The device the model is about, inside a sentence.
    var here: String { get }
    /// That is another computer.
    var isElsewhere: Bool { get }
    /// What the router's owner sees of it, unless the person writes something else.
    var followName: String { get }
    /// Shows what is expected at once, and asks the helper. Returns why it
    /// was refused; the screen is then back as it was.
    func follow(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)?,
                _ call: @escaping @Sendable () async throws -> HelperStatus) async -> String?
    /// Changes the settings; what: for the alert when it is refused.
    func change(_ what: String, _ edit: (inout ClientConfig) -> Void)
    /// Saves a MITM rule list from its editor, which opens again with the
    /// draft when that is refused. base: the settings it was made from.
    func save(_ new: ClientConfig, mitmList draft: MITMListDraft, base: ClientConfig?)
    /// The same for an exit.
    func save(_ new: ClientConfig, exit draft: ExitDraft, base: ClientConfig?)
    /// The way of a policy's, an exit's or a tunnel's connections.
    func pathSheet(_ shown: ShownPath) -> PathSheet
    /// The settings an editor starts from, and what changed of them since.
    func editorBase() -> ClientConfig
    func changedElsewhere(_ base: inout ClientConfig?, _ part: (ClientConfig) -> ClientConfig) -> String?
    /// Says why something about a rule list was not done.
    func listRefused(_ why: String)
    func pickProfile(_ id: Int?)
    /// A refusal that no sheet can show any more.
    func followRefused(_ why: String)
}

extension FollowHost {
    /// Deletes a profile. One followed from a router goes with its policies,
    /// and the router is not followed any more.
    public func deleteFollowed(_ router: String) {
        let helper = helper
        Task {
            if let why = await follow({ $0.follows?.removeAll { $0.router == router } }, { $0.stopFollowing(router, remove: true) },
                                      { try await helper.stopFollowing(router: router, remove: true) }) {
                followRefused(why)
            }
        }
    }
}

/// Asks how a followed policy becomes the person's own, each time.
private struct MakeOwn: ViewModifier {
    let host: any FollowHost
    @Binding var policy: Policy?
    let done: () -> Void

    func body(content: Content) -> some View {
        let name = policy?.name ?? ""
        content.confirmationDialog("Make “\(name)” your own?", isPresented: Binding(get: { policy != nil }, set: { if !$0 { policy = nil } }),
                                   titleVisibility: .visible, presenting: policy) { p in
            Button("Replace the Router's Here") { make(p, keep: false) }
            Button("Keep Both") { make(p, keep: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can edit and move your own policy, and it no longer changes with the router. If it replaces the router's, you can bring that one back in the settings of the router's folder. If you keep both, the router's is switched off here. On the router's own network the router still decides, until you choose another exit for it.")
        }
    }

    private func make(_ p: Policy, keep: Bool) {
        let host = host, helper = host.helper
        Task {
            if let why = await host.follow({ _ in }, { $0.makeOwn(p.id, keep: keep) }, { try await helper.makeOwn(p.id, keep: keep) }) {
                host.followRefused(tr("“\(p.name)” still follows the router. ") + why)
            }
        }
        done()
    }
}

extension View {
    /// The question for `policy`, when it is set. done: an answer was sent.
    public func makesOwn(_ policy: Binding<Policy?>, host: any FollowHost, done: @escaping () -> Void = {}) -> some View {
        modifier(MakeOwn(host: host, policy: policy, done: done))
    }
}

extension FollowHost {
    /// Whether a policy can be made the person's own: the helper knows how.
    public func canMakeOwn(_ p: Policy) -> Bool { p.from != nil && status?.knows("follow_own") == true }
}

/// The saved routers, and whether their policies are followed.
public struct FollowSection: View {
    private let host: any FollowHost
    /// Wraps the sheet about one router (the iPhone's holds alerts back).
    private let sheet: (AnyView) -> AnyView
    @State private var shown: RouterLink?

    public init(host: any FollowHost, sheet: @escaping (AnyView) -> AnyView = { $0 }) {
        self.host = host
        self.sheet = sheet
    }

    public var body: some View {
        let knows = host.status?.knows("follow_router") ?? true
        Section {
            ForEach(host.config.routers) { r in
                LabeledContent {
                    Button(host.status?.following(r.key) == nil ? tr("Follow…") : tr("Show…")) { shown = r }
                        .disabled(!knows)
                } label: {
                    Text(r.title)
                    if let f = host.status?.following(r.key) { Text(f.text) }
                }
            }
        } header: {
            Text("Follow a Router")
        } footer: {
            Text(knows
                ? tr("\(host.here.capitalizedFirst) can use the policies of a router as a profile of its own, also away from the router. When they change on the router, they change here too.")
                : tr("The Snake that runs the policies is older and cannot follow a router. Update it first."))
        }
        .sheet(item: $shown) { r in sheet(AnyView(FollowSheet(host: host, router: r))) }
        .task {
            // SNAKE_TEST_FOLLOW=sheet opens the first router (for pictures).
            if ProcessInfo.processInfo.environment["SNAKE_TEST_FOLLOW"] == "sheet" { shown = host.config.routers.first }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// One router: asking to follow it, and what it is to this device.
public struct FollowSheet: View {
    private let host: any FollowHost
    private let router: RouterLink
    @State private var info: FollowInfo?
    @State private var name: String?
    @State private var problem: String?
    @State private var stopping = false
    /// How many of its own changes wait: what is read meanwhile is older.
    @State private var waiting = 0
    @State private var life = Life()
    @Environment(\.dismiss) private var dismiss

    /// Whether the sheet is still there to say what was refused.
    private final class Life { var on = true }

    public init(host: any FollowHost, router: RouterLink) {
        self.host = host
        self.router = router
    }

    private var now: FollowStatus? { host.status?.following(router.key) }
    private var detail: FollowDetail? { info?.follows.first { $0.router == router.key } }

    public var body: some View {
        let f = now
        NavigationStack {
            Form {
                if let f { state(f) } else { ask }
                if let id = f?.profile {
                    profile(id)
                    tunnels
                    policies
                }
                Complaint(problem)
                if f != nil {
                    Section {
                        Button(f?.profile == nil ? tr("Stop Asking") : tr("Stop Following…"), role: .destructive) {
                            if f?.profile == nil { stop(remove: true) } else { stopping = true }
                        }
                    }
                }
            }
            .navigationTitle(router.title)
            .asSheet()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Stop following “\(router.title)”?", isPresented: $stopping, titleVisibility: .visible) {
                Button("Keep Its Policies as My Own") { stop(remove: false) }
                Button("Remove Its Policies", role: .destructive) { stop(remove: true) }
            } message: {
                Text("Changes on the router no longer arrive here.")
            }
        }
        .task(id: Reading(follows: host.status?.follows, waits: waiting > 0)) { await read() }
        .onDisappear { life.on = false }
        .onAppear { life.on = true }
    }

    /// What makes the details old.
    private struct Reading: Equatable {
        var follows: [FollowStatus]?
        var waits: Bool
    }

    private func read() async {
        guard waiting == 0, let new = try? await host.helper.following(), waiting == 0, !Task.isCancelled else { return }
        info = new
    }

    /// Sends a change; the sheet says why it was refused, after undo.
    private func send(_ expected: @escaping (inout HelperStatus) -> Void, _ change: ((inout ClientConfig) -> Void)? = nil, undo: (() -> Void)? = nil,
                      _ call: @escaping @Sendable () async throws -> HelperStatus) {
        problem = nil
        waiting += 1
        Task {
            let why = await host.follow(expected, change, call)
            waiting -= 1
            guard let why else { return }
            undo?()
            if life.on { problem = why } else { host.followRefused(why) }
        }
    }

    /// Shows these as the policies made their own.
    private func show(_ own: [FollowDetail.Own]) {
        if let i = info?.follows.firstIndex(where: { $0.router == router.key }) { info?.follows[i].own = own }
    }

    private func follow() {
        let helper = host.helper, key = router.key, name = name ?? host.followName
        // Asked again, "" keeps the name it asked with before.
        let sent = now == nil ? name : ""
        send({ $0.asks(key) }) { try await helper.follow(router: key, name: sent) }
    }

    private func stop(remove: Bool) {
        let helper = host.helper, key = router.key
        send({ $0.follows?.removeAll { $0.router == key } }, { $0.stopFollowing(key, remove: remove) }) {
            try await helper.stopFollowing(router: key, remove: remove)
        }
    }

    // MARK: Asking

    @ViewBuilder private var ask: some View {
        Section {
            TextField("Name", text: Binding(get: { name ?? host.followName }, set: { name = $0 }))
            Button("Follow This Router") { follow() }
        } header: {
            Text("Name of This Device")
        } footer: {
            Text("The router's owner sees this name and allows the device on the router's Snake page, under Policies. The device must be on the router's network, or have a tunnel to the router.")
        }
        Section {
            Label("The router's policies become a profile here. You choose when it runs.", systemImage: "square.stack.3d.up")
            Label("When they change on the router, they change here too.", systemImage: "arrow.triangle.2.circlepath")
            Label("The router's tunnel keys are not copied. A tunnel of the same name here is used instead; without one, the traffic goes through the router or is blocked, never out directly.", systemImage: "key.slash")
        } header: {
            Text("What Happens")
        }
    }

    @ViewBuilder private func state(_ f: FollowStatus) -> some View {
        Section {
            LabeledContent("State", value: f.text)
            if f.isWaiting, let code = info?.code {
                LabeledContent("Code") { Text(verbatim: code).font(.title2.monospaced()).textSelection(.enabled) }
            }
            if let checked = f.checked {
                LabeledContent("Last Checked") { Text(checked, format: .dateTime) }
            }
            if let changed = f.changed {
                LabeledContent("Last Change") { Text(changed, format: .dateTime) }
            }
            if f.profile != nil, f.state == "ok" {
                LabeledContent("Changes from Here", value: f.mayEdit == true ? tr("Allowed") : tr("Not Allowed"))
            }
            if let problem = f.problem {
                Label(said(problem).capitalizedFirst, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if !f.isWaiting, f.state != "ok" { Button("Ask Again") { follow() } }
        } footer: {
            switch f.state {
            case "waiting": Text("Open the router's Snake page, go to Policies and allow “\(info?.name ?? host.followName)” if it shows the same code.")
            case "ok": Text(f.mayEdit == true
                ? tr("You can edit the router's policies here. A change is saved on the router and then applies to every device there.")
                : tr("The policies can be changed on the router only. To change them from here too, allow it for this device on the router's Snake page, under Policies."))
            case "refused" where f.profile != nil: Text("The policies stay as they were last, and get no more changes from the router.")
            default: EmptyView()
            }
        }
    }

    // MARK: What it has

    @ViewBuilder private func profile(_ id: Int) -> some View {
        if let p = host.config.profiles.first(where: { $0.id == id }) {
            Section {
                LabeledContent("Profile") {
                    if host.status?.profile?.id == id {
                        Text("\(p.name) (running)")
                    } else {
                        Text(verbatim: p.name)
                        Button("Use Now") { host.pickProfile(id) }
                    }
                }
                Toggle("Default Profile", isOn: Binding(get: { host.config.defaultProfile == id }, set: { on in
                    host.change(tr("Changing the default profile")) { $0.defaultProfile = on ? id : nil }
                }))
            } footer: {
                Text("The default profile runs away from the routers linked to a profile.")
            }
        }
    }

    @ViewBuilder private var tunnels: some View {
        if let list = detail?.tunnels, !list.isEmpty {
            Section {
                ForEach(list) { t in
                    Picker(selection: choice(t)) {
                        Text("Automatic: \(called(t.now))").tag("")
                        ForEach(host.config.tunnels) { Text(verbatim: $0.label).tag($0.id) }
                        if router.tunnel != nil || t.choice == FollowDetail.Tunnel.via {
                            Text("Through the Router").tag(FollowDetail.Tunnel.via)
                        }
                        Text("Blocked").tag(FollowDetail.Tunnel.block)
                    } label: {
                        Text(verbatim: t.label)
                    }
                }
            } header: {
                Text("The Router's Tunnels Here")
            } footer: {
                Text("Choose what \(host.here) uses for each tunnel of the router. Automatic: its tunnel of the same name, else through the router when it has a tunnel to it, else the traffic is blocked. On the router's own network, the router carries the traffic.")
            }
        }
    }

    private func called(_ now: String) -> String {
        switch now {
        case FollowDetail.Tunnel.via: tr("Through the Router")
        case FollowDetail.Tunnel.block: tr("Blocked")
        default: host.config.tunnels.first { $0.id == now }?.label ?? now
        }
    }

    private func choice(_ t: FollowDetail.Tunnel) -> Binding<String> {
        Binding(get: { t.choice }, set: { new in
            guard let i = info?.follows.firstIndex(where: { $0.router == router.key }),
                  let j = info?.follows[i].tunnels.firstIndex(where: { $0.id == t.id }) else { return }
            info?.follows[i].tunnels[j].choice = new
            if !new.isEmpty { info?.follows[i].tunnels[j].now = new }
            var all: [String: String] = [:]
            for t in info?.follows[i].tunnels ?? [] where !t.choice.isEmpty { all[t.id] = t.choice }
            let helper = host.helper, key = router.key, sent = all
            send({ _ in }) { try await helper.setFollowTunnels(router: key, sent) }
        })
    }

    /// The folder of its policies here.
    private var folder: Folder? { host.config.folders.first { $0.from?.router == router.key } }

    @ViewBuilder private var policies: some View {
        Section {
            if let folder {
                Toggle("Policies in This Folder Are On", isOn: Binding(get: { folder.off != true }, set: { on in
                    host.change(tr("Saving the folder “\(folder.name)”")) { c in
                        for i in c.folders.indices where c.folders[i].from?.router == router.key { c.folders[i].off = on ? nil : true }
                    }
                }))
            }
            ForEach(host.config.policies(from: router.key)) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: p.name)
                    FollowNotes(detail?.policies.first { $0.id == p.id }?.notes ?? [])
                }
            }
            if host.config.policies(from: router.key).isEmpty {
                Text("The router has no policy for this device.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Its Policies")
        } footer: {
            switch detail?.others ?? 0 {
            case 0: EmptyView()
            case 1: Text("1 more policy of the router is for other devices, so it is not here.")
            case let n: Text("\(n) more policies of the router are for other devices, so they are not here.")
            }
        }
        if let own = detail?.own, !own.isEmpty {
            Section {
                ForEach(own) { p in
                    LabeledContent {
                        Button("Bring Back") {
                            let helper = host.helper, key = router.key
                            show(own.filter { $0.id != p.id })
                            send({ _ in }, undo: { show(own) }) { try await helper.bringBack(router: key, p.id) }
                        }
                    } label: {
                        Text(verbatim: p.name)
                    }
                }
            } header: {
                Text("Made Your Own")
            } footer: {
                Text("Your own policy is used instead of each of these. If you bring one back, it follows the router again, beside your own.")
            }
        }
    }
}

/// What of a policy is not here as on the router.
struct FollowNotes: View {
    let notes: [String]

    init(_ notes: [String]) { self.notes = notes }

    var body: some View {
        ForEach(notes, id: \.self) { Text(said($0)).font(.caption).foregroundStyle(.secondary) }
    }
}

/// The top of the editor of a followed policy: whose it is, whether it can
/// be changed here, and what of it is not as on the router.
public struct FollowedNote: View {
    private let host: any FollowHost
    private let policy: Policy
    private let from: Origin
    private let edited: Bool
    private let close: () -> Void
    @State private var notes: [String] = []
    @State private var making: Policy?

    /// edited: something was typed that is not saved. close: closes the
    /// editor, as the policy is the person's own now.
    public init(host: any FollowHost, policy: Policy, from: Origin, edited: Bool, close: @escaping () -> Void) {
        self.host = host
        self.policy = policy
        self.from = from
        self.edited = edited
        self.close = close
    }

    public var body: some View {
        let name = host.config.routerName(from)
        Section {
            Label("From the router “\(name)”", systemImage: "wifi.router")
            FollowNotes(notes)
            if host.canMakeOwn(policy) {
                Button("Make It Your Own…") { making = host.config.policies.first { $0.id == policy.id } }
                    .disabled(edited)
                    .makesOwn($making, host: host, done: close)
                if edited { Text("Save or cancel your changes first.").font(.caption).foregroundStyle(.secondary) }
            }
        } footer: {
            Text(host.status?.mayEdit(policy) == true
                ? tr("What you change here is saved on the router, for every device that uses this policy. Its switches are only yours.")
                : tr("Only the router can change this policy. Its switches are yours."))
        }
        .task {
            notes = (try? await host.helper.following())?.follows.first { $0.router == from.router }?
                .policies.first { $0.id == policy.id }?.notes ?? []
        }
    }
}

/// The options of a followed policy that other policies have beside their
/// tunnels.
public struct FollowedOptions: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    /// nil: not read yet.
    @State private var killForced: Bool?

    public init(host: any FollowHost, policy: Binding<Policy>) {
        self.host = host
        _policy = policy
    }

    public var body: some View {
        Section {
            Toggle("Kill Switch", isOn: Binding(get: { policy.killSwitch == true }, set: { policy.killSwitch = $0 }))
                .disabled(killForced != false)
            TunnelChoice(policy: $policy, status: host.status)
                .disabled(!(host.status?.knows("selection") ?? true))
            Picker("Must Come Out In", selection: Binding(get: { policy.country ?? "" }, set: { policy.country = $0.isEmpty ? nil : $0 })) {
                Text("Any Country").tag("")
                ForEach(Country.all(keeping: policy.country), id: \.code) { Text($0.name).tag($0.code) }
            }
        } header: {
            Text("Tunnels")
        } footer: {
            Text([TunnelChoice.note(policy, status: host.status, listed: false),
                  tr("Which tunnels it uses is chosen on the router. The kill switch is always on here while one of them is not on this device.")]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        .task {
            guard let info = try? await host.helper.following() else { return }
            killForced = info.follows.flatMap(\.policies).first { $0.id == policy.id }?.killForced == true
        }
    }
}
#endif
