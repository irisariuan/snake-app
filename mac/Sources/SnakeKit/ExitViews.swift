#if canImport(SwiftUI)
import SwiftUI

// Exits, the same on the Mac and the iPhone (Exits.swift): their list and
// editor, where a policy goes in each profile, and the profiles' table.

/// An exit in its editor, kept when a save is refused.
public struct ExitDraft: Equatable, Identifiable, Sendable {
    public var exit: Exit
    public var isNew: Bool
    /// It was not saved: closing it loses something.
    public var refused = false
    public var id: String { exit.id }

    public init(_ exit: Exit, isNew: Bool = false) {
        self.exit = exit
        self.isNew = isNew
    }
}

@MainActor private var tooOld: String { tr("The Snake that runs the policies is older and would not keep this. Update it first.") }

/// Whether the settings go by exits, and what to do when they do not yet.
public struct ExitsNote: View {
    private let host: any FollowHost
    /// Not in an editor: the policy that is open there would change below it.
    private let makes: Bool

    public init(host: any FollowHost, makes: Bool = true) {
        self.host = host
        self.makes = makes
    }

    public static func shows(_ host: any FollowHost) -> Bool { host.config.useExits != true }

    public var body: some View {
        if let status = host.status, !status.knows("exits") {
            Label("The Snake that runs the policies is older and does not know exits. Until you update it, its policies go on as they are, and where they go cannot be changed here.",
                  systemImage: "arrow.triangle.2.circlepath")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("The policies still say themselves where they go. Snake can make exits of that, which policies share. Nothing changes its way.")
                if makes {
                    Button("Make Exits") { host.change(tr("Making exits")) { $0.useExits = true } }
                } else {
                    Text("You can do that on the Exits page.")
                }
            }
        }
    }
}

/// One exit in a list.
public struct ExitRow: View {
    private let exit: Exit
    private let host: any FollowHost

    public init(_ exit: Exit, host: any FollowHost) {
        self.exit = exit
        self.host = host
    }

    public var body: some View {
        let users = host.config.policies(usingExit: exit.id).count
        LabeledContent {
            Text(users == 0 ? tr("Not used") : users == 1 ? tr("1 policy") : tr("\(users) policies"))
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: exit.name).foregroundStyle(.primary)
                    Text(verbatim: [host.config.detail(of: exit, here: host.here), host.keepsHere(exit.synced)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: exit.symbol).foregroundStyle(blocked ? .orange : .accentColor)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Its tunnels or router are not on this device.
    private var blocked: Bool { !exit.isBuiltIn && exit.kind == .tunnels && exit.tunnels.isEmpty }
}

/// The editor of an exit, and the question before one is deleted.
private struct EditsExits: ViewModifier {
    let host: any FollowHost
    @Binding var editing: ExitDraft?
    @Binding var deleting: Exit?
    let sheet: (AnyView) -> AnyView

    func body(content: Content) -> some View {
        content
            .sheet(item: $editing) { sheet(AnyView(ExitEditor(host: host, draft: $0))) }
            .confirmationDialog(tr("Delete the exit “\(deleting?.name ?? "")”?"),
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { e in
                let c = host.config
                if c.policies(usingExit: e.id).isEmpty {
                    Button("Delete", role: .destructive) { remove(e, for: Exit.blockID) }
                } else {
                    ForEach(c.exits.filter { $0.id != e.id && $0.kind != .direct }.prefix(3)) { other in
                        Button(tr("Delete, and Use “\(other.name)” Instead"), role: .destructive) { remove(e, for: other.id) }
                    }
                    Button("Delete, and Block Its Policies", role: .destructive) { remove(e, for: Exit.blockID) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { e in
                let names = host.config.policies(usingExit: e.id).map { "“\($0.name)”" }
                Text(verbatim: names.isEmpty ? tr("No policy uses it. Its tunnels stay.")
                    : tr("\(names.formatted(.list(type: .and))) go through it. Its tunnels stay."))
            }
    }

    private func remove(_ e: Exit, for other: String) {
        host.change(tr("Deleting the exit “\(e.name)”")) { $0.removeExit(id: e.id, for: other) }
    }
}

extension View {
    /// - Parameter sheet: wraps the editor (the iPhone's holds alerts back).
    public func editsExits(_ host: any FollowHost, editing: Binding<ExitDraft?>, deleting: Binding<Exit?>,
                           sheet: @escaping (AnyView) -> AnyView = { $0 }) -> some View {
        modifier(EditsExits(host: host, editing: editing, deleting: deleting, sheet: sheet))
    }
}

// MARK: The editor

public struct ExitEditor: View {
    private let host: any FollowHost
    private let first: ExitDraft
    @State private var exit: Exit
    @State private var dns = DNSDraft()
    @State private var base: ClientConfig?
    @State private var complaint: String?
    @State private var leaving = false
    /// Tunnels that come to exits that share their whole list.
    @State private var asking: [Tunnel] = []
    @State private var path: ShownPath?
    @State private var keep = KeepHere()
    @Environment(\.dismiss) private var dismiss

    public init(host: any FollowHost, draft: ExitDraft) {
        self.host = host
        first = draft
        _exit = State(initialValue: draft.exit)
    }

    private var changed: Bool { first.refused || exit != first.exit || keep.takes || dns.shown(exit.leak ?? Leak()).missing != nil }
    private func knows(_ feature: String) -> Bool { host.status?.knows(feature) ?? true }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $exit.name)
                    if exit.kind == .tunnels || exit.kind == .router {
                        Picker("Goes Through", selection: $exit.kind) {
                            Text("My Tunnels").tag(Exit.Kind.tunnels)
                            if !host.config.routers.isEmpty || exit.kind == .router { Text("A Router").tag(Exit.Kind.router) }
                        }
                    } else {
                        LabeledContent("Goes Through", value: host.config.summary(of: exit, here: host.here))
                    }
                } footer: {
                    if host.config.exitNameTaken(exit.name, except: exit.id) {
                        Text("Another exit is already called that. Choose another name.").foregroundStyle(.red)
                    }
                }
                if exit.kind == .router { router }
                if exit.kind == .tunnels || exit.kind == .router && exit.fallback != "block" { tunnels }
                KeepHereSection(host: host, item: first.isNew ? nil : first.exit.synced, name: first.exit.name, mark: $exit.onlyHere, keep: $keep)
                if !first.isNew, exit.onlyHere != true, let sync = host.sync, sync.sharesByExit, exit.kind == .tunnels || exit.kind == .router && exit.fallback != "block",
                   let saved = host.config.exits.first(where: { $0.id == exit.id }), let uid = saved.uid {
                    SharedTunnelsSection(sync: sync, exit: uid, tunnels: host.config.tunnels.filter { saved.tunnels.contains($0.id) })
                }
                if exit.kind == .tunnels || exit.kind == .router { safety }
                if exit.kind != .block { LeakSections(host: host, leak: leak, draft: $dns, chooses: true, owner: .exit(exit.id)) }
                if let complaint {
                    Section {
                        Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Section("Used by") {
                    let names = first.isNew ? [] : host.config.policies(usingExit: exit.id).map(\.name)
                    Text(verbatim: names.isEmpty ? tr("No policy goes through it yet. Choose it in a policy.") : names.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                    // The way of the exit as it is saved.
                    if !first.isNew {
                        Button("Show Path…") { path = ShownPath(first.exit) }.disabled(changed)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(first.isNew ? tr("New Exit") : tr("Exit"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { leaving = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(exit.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 560, minHeight: 460, idealHeight: 640)
        #endif
        .asksToKeepHere($keep, mark: $exit.onlyHere, host: host) { save() }
        .asksToDiscard(changed, asking: $leaving) { dismiss() }
        .asksToSave($asking, sync: host.sync) { save(saving: $0) }
        .sheet(item: $path) { host.pathSheet($0) }
        .onAppear { if base == nil { base = host.editorBase() } }
    }

    private var leak: Binding<Leak> {
        Binding(get: { exit.leak ?? Leak() }, set: { exit.leak = $0.isEmpty ? nil : $0 })
    }

    @ViewBuilder private var tunnels: some View {
        Section {
            TunnelOrder(host: host, tunnels: $exit.tunnels, missing: $exit.missing, ordered: exit.ordered)
            if exit.tunnels.count > 1 {
                TunnelChoice(policy: selecting, status: host.status).disabled(!knows("selection"))
            }
        } header: {
            Text(exit.kind == .router ? tr("When the Router Cannot Be Reached") : tr("Tunnels"))
        } footer: {
            if exit.tunnels.count > 1 { Text(TunnelChoice.note(selecting.wrappedValue, status: host.status)) }
        }
    }

    /// The part of a policy that TunnelChoice edits.
    private var selecting: Binding<Policy> {
        Binding(get: {
            var p = Policy(id: 0, name: "")
            p.selection = exit.selection
            return p
        }, set: { exit.selection = $0.selection })
    }

    @ViewBuilder private var router: some View {
        let chosen = host.config.savedRouter(key: exit.router ?? "")
        Section {
            Picker("Router", selection: Binding(get: { exit.router ?? "" }, set: {
                guard $0 != exit.router ?? "" else { return }
                (exit.router, exit.routerPolicy, exit.routerTunnel) = ($0.isEmpty ? nil : $0, nil, nil)
                exit.missing?.removeAll { $0.kind == Missing.router }
            })) {
                if chosen == nil { Text(exit.router == nil ? tr("Choose…") : tr("A Router Not Saved Here")).tag(exit.router ?? "") }
                ForEach(host.config.routers) { Text($0.title).tag($0.key) }
            }
            if let chosen {
                Picker("There, It Follows", selection: Binding(get: { exit.routerPolicy ?? "" }, set: {
                    if $0 != exit.routerPolicy ?? "" { exit.routerTunnel = nil }
                    exit.routerPolicy = $0.isEmpty ? nil : $0
                })) {
                    Text("The Router’s Own Rules").tag("")
                    ForEach(offered(chosen), id: \.self) { Text(verbatim: $0).tag($0) }
                }
                routerTunnel(host.status?.home?.offered(Place(action: .routerPolicy, routerPolicy: exit.routerPolicy), at: chosen.key))
                if chosen.tunnel == nil {
                    Label("Away from its network it cannot be reached: no tunnel to it is chosen yet. Choose one in the router’s settings.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("When It Cannot Be Reached", selection: Binding(get: { exit.fallback == "block" }, set: { exit.fallback = $0 ? "block" : nil })) {
                Text("Use My Tunnels").tag(false)
                Text("Block").tag(true)
            }
        } header: {
            Text("Router")
        } footer: {
            Text(tr("On the router’s network the traffic is handed to it. Elsewhere it goes there through the tunnel to the router."))
        }
    }

    /// The tunnel of the router's policy, when the router lets devices pick.
    @ViewBuilder private func routerTunnel(_ here: RouterPolicy?) -> some View {
        let choices = here?.choices ?? []
        if exit.routerPolicy != nil, !choices.isEmpty || exit.routerTunnel != nil {
            let picked = here?.choice(exit.routerTunnel)
            Picker("Tunnel", selection: Binding(get: { exit.routerTunnel ?? "" }, set: { exit.routerTunnel = $0.isEmpty ? nil : $0 })) {
                Text(verbatim: here?.activeLabel.map { tr("Automatic (now \($0))") } ?? tr("Automatic")).tag("")
                ForEach(choices) { Text(verbatim: $0.label).tag($0.tunnel) }
                if let t = exit.routerTunnel, picked == nil { Text(verbatim: Tunnel.routerLabel(id: t)).tag(t) }
            }
            if exit.routerTunnel != nil, here != nil, picked?.usable != true {
                Label(picked == nil ? tr("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                    : tr("This tunnel cannot be used now. The router's policy chooses another one until it works again."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    /// The router's policies: live on its network, else as last seen.
    private func offered(_ r: RouterLink) -> [String] {
        var names = (host.status.map { $0.offered(by: r) } ?? r.offered) ?? []
        if let chosen = exit.routerPolicy, !names.contains(chosen) { names.append(chosen) }
        return names
    }

    private var safety: some View {
        Section {
            Toggle(isOn: Binding(get: { exit.blocksOtherwise }, set: { exit.killSwitch = $0 })) {
                Text("Kill Switch")
                Text(exit.blocksOtherwise ? tr("When nothing above works, the traffic is blocked.") : tr("When nothing above works, the traffic goes out without a tunnel."))
            }
            .disabled(exit.kind == .router && exit.fallback == "block")
            Picker("Must Come Out In", selection: Binding(get: { exit.country ?? "" }, set: { exit.country = $0.isEmpty ? nil : $0 })) {
                Text("Any Country").tag("")
                ForEach(Country.all(keeping: exit.country), id: \.code) { Text($0.name).tag($0.code) }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .disabled(!knows("country"))
        } footer: {
            Text(!knows("country") ? tooOld
                : tr("A tunnel known to come out in another country is not used, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used."))
        }
    }

    /// - Parameter saving: the tunnels to save in iCloud too; nil: not asked.
    private func save(saving: Set<String>? = nil) {
        complaint = nil
        guard keep.isAnswered(host, first.isNew ? nil : first.exit.synced, name: first.exit.name, mark: exit.onlyHere) else { return }
        if keep.takes {
            host.settle(.take, of: first.exit.synced)
            return dismiss()
        }
        var e = exit
        e.name = e.name.trimmingCharacters(in: .whitespaces)
        if host.config.exitNameTaken(e.name, except: e.id) {
            complaint = tr("Another exit is already called that. Choose another name.")
            return
        }
        if e.kind == .router, (e.router ?? "").isEmpty {
            complaint = tr("Choose the router it goes through.")
            return
        }
        if e.kind == .tunnels, e.tunnels.isEmpty, (e.missing ?? []).allSatisfy({ $0.kind == Missing.router }) {
            complaint = tr("Choose at least one tunnel.")
            return
        }
        if let missing = dns.shown(e.leak ?? Leak()).missing {
            complaint = missing
            return
        }
        if !first.isNew, let why = host.changedElsewhere(&base, { c in
            var part = ClientConfig()
            part.exits = c.exits.filter { $0.id == e.id }
            return part
        }) {
            complaint = why
            return
        }
        var c = host.config
        // The id may have been taken meanwhile, by another app.
        if first.isNew { e.id = c.newExit().id }
        c.saveExit(e)
        if saving == nil, let new = host.sync?.toAsk(c, since: host.config), !new.isEmpty {
            asking = new
            return
        }
        host.save(c, exit: ExitDraft(e, isNew: first.isNew), base: base)
        host.settle(keep.choice, of: first.isNew ? nil : first.exit.synced)
        if let saving, let sync = host.sync { Task { await sync.saveInICloud(saving) } }
        dismiss()
    }
}

/// Tunnels in the order they are tried.
public struct TunnelOrder: View {
    private let host: any FollowHost
    @Binding private var tunnels: [String]
    @Binding private var missing: [Missing]?
    private let ordered: Bool

    public init(host: any FollowHost, tunnels: Binding<[String]>, missing: Binding<[Missing]?>, ordered: Bool) {
        self.host = host
        _tunnels = tunnels
        _missing = missing
        self.ordered = ordered
    }

    public var body: some View {
        let all = host.config.tunnels
        MissingRows($missing, here: host.here, chosen: !tunnels.isEmpty)
        ForEach(Array(tunnels.enumerated()), id: \.element) { index, id in
            HStack {
                Text(verbatim: "\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text(verbatim: all.first { $0.id == id }?.label ?? id)
                    if index == 0, ordered, tunnels.count > 1 { Text("First Choice").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("Move Up", systemImage: "chevron.up") { tunnels.swapAt(index, index - 1) }
                    .disabled(index == 0)
                Button("Move Down", systemImage: "chevron.down") { tunnels.swapAt(index, index + 1) }
                    .disabled(index == tunnels.count - 1)
                Button("Remove", systemImage: "minus.circle", role: .destructive) { tunnels.remove(at: index) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        let unused = all.filter { !tunnels.contains($0.id) }
        if !unused.isEmpty {
            Menu("Add Tunnel") {
                ForEach(unused) { t in Button(t.label) { tunnels.append(t.id) } }
            }
            .fixedSize()
        } else if all.isEmpty {
            Text("Add a tunnel first.").foregroundStyle(.secondary)
        }
    }
}

// MARK: Privacy

/// Which server looks names up, and what could get around the tunnel.
public struct LeakSections: View {
    private let host: any FollowHost
    @Binding private var leak: Leak
    @Binding private var draft: DNSDraft
    /// A value picked for encrypted DNS wins over "for all apps". Not one of
    /// a policy that follows a router, which has the router's words.
    private let chooses: Bool
    private let owner: LeakOwner

    public init(host: any FollowHost, leak: Binding<Leak>, draft: Binding<DNSDraft>, chooses: Bool, owner: LeakOwner) {
        self.host = host
        _leak = leak
        _draft = draft
        self.chooses = chooses
        self.owner = owner
    }

    private func knows(_ feature: String) -> Bool { host.status?.knows(feature) ?? true }
    private var dns: DNSChoice { draft.shown(leak) }

    private func part<T>(_ field: WritableKeyPath<DNSChoice, T>) -> Binding<T> {
        Binding(get: { dns[keyPath: field] }, set: {
            var c = dns
            c[keyPath: field] = $0
            draft.type(c, into: &leak)
        })
    }

    public var body: some View {
        Section {
            field(tr("DNS Server"), part(\.server), prompt: tr("The tunnel's own"))
            if dns.hasServer { encryption }
        } header: {
            Text("Name Lookups")
        }
        Section {
            let now = host.config.chosen(leak), usual = host.config.inheritedDNS(Leak())
            row(tr("Block DNS over TLS"), tr("Port 853, also DNS over QUIC."),
                Binding(get: { chooses ? now.blockDoT ?? usual.dot : leak.blockDoT == true },
                        set: { if chooses { leak.choose(dot: $0) } else { leak.blockDoT = $0 } }),
                known: !chooses || knows("own_dns") || host.config.dotMode == .policy, wide: .dnsOverTLS)
            row(tr("Block Known DNS over HTTPS"), tr("Google, Cloudflare, Quad9 and other public resolvers, as on the router."),
                Binding(get: { chooses ? now.blockDoH ?? usual.doh : leak.blockDoH == true },
                        set: { if chooses { leak.choose(doh: $0) } else { leak.blockDoH = $0 } }),
                known: !chooses || knows("own_dns") || host.config.dohMode == .policy, wide: .dnsOverHTTPS)
            if chooses {
                row(tr("Ask Firefox and iCloud Private Relay to Use Plain DNS"), tr("For the names of its policies, or that their apps look up."),
                    Binding(get: { leak.dohCanary ?? usual.canary }, set: { leak.dohCanary = $0 }), known: knows("own_dns"))
            }
            row(tr("Block QUIC"), tr("UDP 443. Browsers fall back to ordinary HTTPS."),
                Binding(get: { leak.blockQUIC == true }, set: { leak.blockQUIC = $0 }), wide: .quic)
            row(tr("Calls Follow the Policy"), tr("WebRTC. Calls and video chats begun on the policy's sites go its way too, not around it."),
                Binding(get: { leak.webRTC == true }, set: { leak.webRTC = $0 }), known: knows("webrtc"))
            Picker(selection: Binding(get: { leak.ipv6 == "block" ? "block" : "tunnel" }, set: { leak.ipv6 = $0 })) {
                Text("Through the Tunnel").tag("tunnel")
                Text("Block").tag("block")
            } label: {
                Text(verbatim: "IPv6")
                if leak.ipv6 != "block", let why = elsewhere(.ipv6) { Text(verbatim: why) }
            }
        } header: {
            Text("Privacy")
        } footer: {
            Text("Closes ways around the tunnel. It counts while the traffic goes through a tunnel or router.")
        }
    }

    /// - Parameter wide: the option, where another policy's can count here too.
    private func row(_ title: String, _ detail: String, _ on: Binding<Bool>, known: Bool = true, wide: WideOption? = nil) -> some View {
        let why = on.wrappedValue ? nil : wide.flatMap(elsewhere)
        return Toggle(isOn: on) {
            Text(verbatim: title)
            Text(verbatim: [known ? detail : tooOld, why].compactMap { $0 }.joined(separator: "\n"))
        }
        .disabled(!known)
    }

    /// Why an option that is off here is blocked all the same.
    private func elsewhere(_ option: WideOption) -> String? {
        let home = host.status?.home
        return host.config.stillBlocked(option, for: owner, at: home?.state == HomeStatus.home ? home?.key : nil)
    }

    /// How a server of one's own is asked.
    @ViewBuilder private var encryption: some View {
        let known = knows("dns_protocol")
        Picker(selection: part(\.over)) {
            Text("Unencrypted").tag(DNSChoice.Over.plain)
            Text("Over TLS").tag(DNSChoice.Over.tls)
            Text("Over HTTPS").tag(DNSChoice.Over.https)
        } label: {
            Text("Ask It")
            Text(known ? tr("Through the tunnel either way. Encrypted, the tunnel's server cannot read or change the lookups.") : tooOld)
        }
        .disabled(!known)
        if dns.over != .plain {
            field(tr("Certificate Name"), part(\.name), prompt: dns.usualName ?? "dns.example.org")
            if dns.over == .https { field(tr("Path"), part(\.path), prompt: "/dns-query") }
            if let missing = dns.missing {
                Label(missing, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, prompt: String) -> some View {
        #if os(iOS)
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text(verbatim: prompt))
                .multilineTextAlignment(.trailing)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        #else
        TextField(title, text: text, prompt: Text(verbatim: prompt))
        #endif
    }
}

// MARK: Where a policy goes

/// The ways out to choose from, for a picker over exits' ids. A tunnel or
/// router that no exit is about alone can be picked too: it becomes one.
public struct ExitChoices: View {
    private let config: ClientConfig
    private let chosen: String?

    public init(_ config: ClientConfig, chosen: String?) {
        self.config = config
        self.chosen = chosen
    }

    public var body: some View {
        if let chosen, config.exit(chosen) == nil { Text(verbatim: tr("An exit that is gone")).tag(chosen) }
        ForEach(config.exits) { Text(verbatim: $0.name).tag($0.id) }
        Divider()
        Text("Direct").tag(Exit.directID)
        Text("Block").tag(Exit.blockID)
        let tunnels = config.tunnelsWithoutExit, routers = config.routersWithoutExit
        if !tunnels.isEmpty || !routers.isEmpty {
            Divider()
            ForEach(tunnels) { Text(verbatim: tr("Tunnel \($0.label)")).tag(Exit.only(tunnel: $0.id)) }
            ForEach(routers) { Text(verbatim: tr("Router \($0.title)")).tag(Exit.only(router: $0.key)) }
        }
    }
}

/// In a policy's editor: which exit it has, in each profile.
public struct GoesTo: View {
    private let host: any FollowHost
    @Binding private var policy: Policy
    @Binding private var way: PolicyExits

    public init(host: any FollowHost, policy: Binding<Policy>, way: Binding<PolicyExits>) {
        self.host = host
        _policy = policy
        _way = way
    }

    public var body: some View {
        let c = host.config
        if ExitsNote.shows(host), policy.from == nil {
            Section("Goes To") { ExitsNote(host: host, makes: false) }
        }
        Section {
            if policy.from == nil, !ExitsNote.shows(host) {
                let one = way.single(policy)
                Picker("Goes To", selection: Binding(get: { one ?? "" }, set: { if !$0.isEmpty { way.setAll($0, &policy) } })) {
                    if one == nil { Text((policy.exit ?? "").isEmpty ? tr("Choose…") : tr("Depends on the Profile")).tag("") }
                    ExitChoices(c, chosen: one)
                }
                if let e = c.exit(one) {
                    Text(verbatim: c.detail(of: e, here: host.here)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if c.profiles.isEmpty { Toggle("On", isOn: $policy.enabled) }
        } header: {
            Text("Goes To")
        } footer: {
            if policy.from == nil { Text("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Change exits on the Exits page.") }
        }
        if !c.profiles.isEmpty {
            Section {
                ForEach(c.profiles) { p in line(p.name, profile: p.id) }
                line(tr("When No Profile Runs"), profile: nil)
            } header: {
                Text("In Each Profile")
            } footer: {
                Text("Switching the profile switches this too: a policy can be off in one and go elsewhere in another.")
            }
        }
    }

    @ViewBuilder private func line(_ title: String, profile: Int?) -> some View {
        if policy.from != nil || ExitsNote.shows(host) {
            Toggle(title, isOn: Binding(get: { way.isOn(policy, in: profile) }, set: { way.setOn($0, &policy, in: profile) }))
        } else {
            let now = way.isOn(policy, in: profile) ? way.exit(policy, in: profile) ?? "" : Self.off
            Picker(title, selection: Binding(get: { now }, set: { new in
                if new == Self.off { way.setOn(false, &policy, in: profile) } else if !new.isEmpty { way.set(new, &policy, in: profile) }
            })) {
                Text("Off").tag(Self.off)
                if now.isEmpty { Text("Choose…").tag("") }
                Divider()
                ExitChoices(host.config, chosen: now.isEmpty || now == Self.off ? nil : now)
            }
        }
    }

    private static let off = "off"
}

// MARK: Profiles

/// The policies of one profile: off, or the exit each has while it runs.
public struct ProfilePolicies: View {
    private let host: any FollowHost
    @Binding private var profile: Profile

    public init(host: any FollowHost, profile: Binding<Profile>) {
        self.host = host
        _profile = profile
    }

    public var body: some View {
        ForEach(host.config.policies) { p in
            WayPicker(host: host, policy: p, profile: profile) { new in
                profile.setWay(new, of: p)
            } label: {
                Text(verbatim: p.name)
            }
        }
    }
}

/// Off or an exit, for one policy in one profile; only on and off when it has
/// no exit of the person's (it follows a router).
private struct WayPicker<L: View>: View {
    let host: any FollowHost
    let policy: Policy
    /// nil: while none runs.
    let profile: Profile?
    /// nil: off; "": on, as it was.
    let set: (String?) -> Void
    @ViewBuilder let label: L

    private var isOn: Bool { profile?.policies.contains(policy.id) ?? policy.enabled }
    private var exit: String { (profile?.exits?[String(policy.id)] ?? policy.exit) ?? "" }

    var body: some View {
        if policy.from != nil || ExitsNote.shows(host) {
            Toggle(isOn: Binding(get: { isOn }, set: { set($0 ? "" : nil) })) { label }
        } else {
            Picker(selection: Binding(get: { isOn ? exit : "off" }, set: { set($0 == "off" ? nil : $0) })) {
                Text("Off").tag("off")
                if exit.isEmpty { Text("On").tag("") }
                Divider()
                ExitChoices(host.config, chosen: exit.isEmpty ? nil : exit)
            } label: { label }
        }
    }
}

/// Policies down, profiles across: what each does where. Changes apply at
/// once.
public struct ProfileTable: View {
    private let host: any FollowHost
    private let running: Int?
    /// Waits for the answer about tunnels that are not in iCloud.
    @State private var asking: [Tunnel] = []
    @State private var waiting: ((inout ClientConfig) -> Void, String)?

    /// - Parameter running: the profile that runs now.
    public init(host: any FollowHost, running: Int?) {
        self.host = host
        self.running = running
    }

    public var body: some View {
        let c = host.config
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Policy")
                    ForEach(c.profiles) { head($0.name, runs: $0.id == running) }
                    head(tr("No Profile"), runs: running == nil)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(c.policies) { p in
                    GridRow {
                        Text(verbatim: p.name).lineLimit(1)
                        ForEach(c.profiles) { cell(p, in: $0) }
                        cell(p, in: nil)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .asksToSave($asking, sync: host.sync) { saving in
            guard let (edit, what) = waiting else { return }
            host.change(what, edit)
            if let sync = host.sync { Task { await sync.saveInICloud(saving) } }
        }
    }

    private func change(_ what: String, _ edit: @escaping (inout ClientConfig) -> Void) {
        var c = host.config
        edit(&c)
        if let new = host.sync?.toAsk(c, since: host.config), !new.isEmpty {
            (waiting, asking) = ((edit, what), new)
        } else {
            host.change(what, edit)
        }
    }

    private func head(_ name: String, runs: Bool) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: name).lineLimit(1)
            if runs { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Running") }
        }
    }

    private func cell(_ p: Policy, in profile: Profile?) -> some View {
        WayPicker(host: host, policy: p, profile: profile) { new in
            change(tr("Changing “\(p.name)”")) { c in
                if let profile {
                    guard let i = c.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
                    c.profiles[i].setWay(new, of: p)
                } else if let i = c.policies.firstIndex(where: { $0.id == p.id }) {
                    var way = PolicyExits(p, in: c)
                    if let new { way.set(new, &c.policies[i], in: nil) } else { c.policies[i].enabled = false }
                    c.apply(way, to: p.id)
                }
            }
        } label: {
            Text(verbatim: tr("\(p.name) in \(profile?.name ?? tr("No Profile"))"))
        }
        .labelsHidden()
        .fixedSize()
    }
}
#endif
