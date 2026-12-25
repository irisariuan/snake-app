import SnakeMobile
import SwiftUI

/// Words for routers and for what a policy does at a place.
enum PlaceText {
    static func title(_ r: RouterLink) -> String { r.title }

    static func describe(_ pl: Place, in c: ClientConfig) -> String {
        switch pl.kind {
        case .tunnel: return tr("My tunnels")
        case .via:
            let name = c.savedRouter(key: pl.via ?? "").map(title) ?? tr("a router")
            return tr("Via \(name)")
        case .direct: return tr("Directly")
        case .block: return tr("Blocked")
        case .routerPolicy: return tr("Router's \"\(pl.routerPolicy ?? "")\"")
        case .routerDecides, nil: return tr("Router decides")
        }
    }
}

/// Unset, on or off: a setting a policy or folder may leave to the level above.
enum Tri: Hashable {
    case inherit, on, off

    init(_ b: Bool?) { self = b.map { $0 ? .on : .off } ?? .inherit }

    var value: Bool? {
        switch self {
        case .inherit: return nil
        case .on: return true
        case .off: return false
        }
    }
}

/// A picker for a setting that can be inherited, saying what it inherits.
struct TriPicker: View {
    @Environment(\.levelAbove) private var above
    let title: String
    var detail: String? = nil
    @Binding var value: Bool?
    /// What an unset value comes to (nil: there is nothing above).
    let inherited: Bool?

    var body: some View {
        Picker(selection: Binding(get: { Tri(value) }, set: { value = $0.value })) {
            if let inherited {
                Text(asAbove(above, inherited ? tr("On") : tr("Off"))).tag(Tri.inherit)
            } else {
                Text("Default (Off)").tag(Tri.inherit)
            }
            Text("On").tag(Tri.on)
            Text("Off").tag(Tri.off)
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// An ordered list of tunnels: tried from the top.
struct TunnelListEditor: View {
    @Environment(\.levelAbove) private var above
    @Environment(AppModel.self) private var model
    @Binding var tunnels: [String]
    /// What it names and the device lacks.
    @Binding var missing: [Missing]?
    /// Shown while the list is empty and something above gives tunnels.
    var inherited: [String] = []
    var inheritedMissing: [Missing]? = nil
    /// False: they are used by speed, so the top one is not the first choice.
    var ordered = true

    var body: some View {
        if model.config.tunnels.isEmpty {
            Text("Import a tunnel on the \(model.page(tr("Tunnels"))) first.")
                .foregroundStyle(.secondary)
        }
        if tunnels.isEmpty && !names.isEmpty && !(missing ?? []).contains(where: { $0.kind == Missing.tunnel }) {
            LabeledContent(above, value: names.joined(separator: tr(", then ")))
                .foregroundStyle(.secondary)
        }
        MissingRows($missing, here: model.here, chosen: !tunnels.isEmpty)
        ForEach(Array(tunnels.enumerated()), id: \.element) { index, id in
            HStack {
                Text(verbatim: "\(index + 1).")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text(model.tunnelName(id))
                    if index == 0, ordered {
                        Text("First Choice")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Move Up", systemImage: "chevron.up") { move(index, by: -1) }
                    .disabled(index == 0)
                Button("Move Down", systemImage: "chevron.down") { move(index, by: 1) }
                    .disabled(index == tunnels.count - 1)
                Button("Remove", systemImage: "minus.circle", role: .destructive) {
                    tunnels.remove(at: index)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        let unused = model.config.tunnels.filter { !tunnels.contains($0.id) }
        if !unused.isEmpty {
            Menu("Add Tunnel") {
                ForEach(unused) { t in
                    Button(t.label) { tunnels.append(t.id) }
                }
            }
        }
    }

    /// The inherited tunnels.
    private var names: [String] {
        inherited.map(model.tunnelName) + (inheritedMissing ?? []).filter { $0.kind == Missing.tunnel }.map { tr("\($0.name ?? "") (not on \(model.here))") }
    }

    private func move(_ index: Int, by step: Int) {
        let to = index + step
        guard tunnels.indices.contains(to) else { return }
        tunnels.swapAt(index, to)
    }
}

/// Leak protection switches, each of which may be inherited.
struct LeakEditor: View {
    @Environment(\.levelAbove) private var level
    @Binding var leak: Leak
    /// What the level above gives (nil: nothing is above).
    let inherited: Leak?
    /// What is typed about the DNS server. Kept by the page, which does not
    /// save while it is half a setting.
    @Binding var draft: DNSDraft
    @Environment(AppModel.self) private var model

    private var dns: DNSChoice { draft.shown(leak) }

    private func part<T>(_ field: WritableKeyPath<DNSChoice, T>) -> Binding<T> {
        Binding(get: { dns[keyPath: field] }, set: {
            var c = dns
            c[keyPath: field] = $0
            draft.type(c, into: &leak)
        })
    }

    /// How a server of one's own is asked.
    @ViewBuilder private var encryption: some View {
        let known = model.status?.knows("dns_protocol") ?? true
        Picker(selection: part(\.over)) {
            Text("Unencrypted").tag(DNSChoice.Over.plain)
            Text("Over TLS").tag(DNSChoice.Over.tls)
            Text("Over HTTPS").tag(DNSChoice.Over.https)
        } label: {
            Text("Ask It")
            Text(known ? tr("Through the tunnel either way. Encrypted, the tunnel's server cannot read or change the lookups.")
                 : tr("The Snake that runs the policies is older and would not keep this. Update it first."))
        }
        .disabled(!known)
        if dns.over != .plain {
            LabeledContent("Certificate Name") {
                TextField("Certificate Name", text: part(\.name), prompt: Text(verbatim: dns.usualName ?? "dns.example.org"))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if dns.over == .https {
                LabeledContent("Path") {
                    TextField("Path", text: part(\.path), prompt: Text(verbatim: "/dns-query"))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            if let missing = dns.missing {
                Label(missing, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    var body: some View {
        LabeledContent("DNS Server") {
            TextField("DNS Server", text: part(\.server),
                      prompt: Text(inherited.flatMap { $0.dnsServer == nil ? nil : asAbove(level, DNSChoice($0).text) } ?? tr("The tunnel's own")))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        if dns.hasServer { encryption }
        TriPicker(title: tr("Block DNS over TLS"), detail: tr("Port 853, also DNS over QUIC."), value: dot,
                  inherited: above?.dot)
            .disabled(!takes(model.config.dotMode))
        TriPicker(title: tr("Block Known DNS over HTTPS"), detail: tr("Google, Cloudflare, Quad9 and other public resolvers, as on the router."),
                  value: doh, inherited: above?.doh)
            .disabled(!takes(model.config.dohMode))
        if let above {
            TriPicker(title: tr("Ask Firefox and iCloud Private Relay to Use Plain DNS"), detail: knowsOwn ? tr("For the names this policy takes, or its apps look up, with or without a tunnel.")
                          : tr("The Snake that runs the policies is older and would not keep this. Update it first."),
                      value: $leak.dohCanary, inherited: above.canary)
                .disabled(!knowsOwn)
        }
        TriPicker(title: tr("Block QUIC"), detail: tr("UDP 443. Browsers fall back to ordinary HTTPS."), value: $leak.blockQUIC,
                  inherited: inherited.map { $0.blockQUIC ?? false })
        let knowsCalls = model.status?.knows("webrtc") ?? true
        TriPicker(title: tr("Calls Follow the Policy"),
                  detail: knowsCalls ? tr("WebRTC. Calls and video chats begun on the policy's sites go its way too, not around it.")
                      : tr("The Snake that runs the policies is older and would not keep this. Update it first."),
                  value: $leak.webRTC, inherited: inherited.map { $0.webRTC ?? false })
            .disabled(!knowsCalls)
        Picker("IPv6", selection: Binding(get: { leak.ipv6 ?? "" }, set: { leak.ipv6 = $0.isEmpty ? nil : $0 })) {
            Text(inherited.map { asAbove(level, $0.ipv6 == "block" ? tr("Block") : tr("Through the Tunnel")) } ?? tr("Default (Through the Tunnel)")).tag("")
            Text("Through the Tunnel").tag("tunnel")
            Text("Block").tag("block")
        }
    }

    private var knowsOwn: Bool { model.status?.knows("own_dns") ?? true }

    /// Whether a value picked here counts: an older Snake lets a
    /// device-wide "for all apps" win over it.
    private func takes(_ mode: EncryptedDNS.Mode) -> Bool { inherited == nil || knowsOwn || mode == .policy }

    /// What the encrypted DNS rows inherit (nil: nothing is above).
    private var above: (dot: Bool, doh: Bool, canary: Bool)? { inherited.map(model.config.inheritedDNS) }

    /// A value that a device-wide "for all apps" wins over shows as
    /// inherited, which is what it does. One picked here wins.
    private var dot: Binding<Bool?> {
        guard inherited != nil else { return $leak.blockDoT }
        return Binding(get: { model.config.chosen(leak).blockDoT }, set: { leak.choose(dot: $0) })
    }

    private var doh: Binding<Bool?> {
        guard inherited != nil else { return $leak.blockDoH }
        return Binding(get: { model.config.chosen(leak).blockDoH }, set: { leak.choose(doh: $0) })
    }
}

/// Picks what a policy does at one place.
struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    let title: String
    @Binding var place: Place
    /// The router whose network this is (nil: away).
    let router: RouterLink?
    /// The label of "not set" (nil: it must be set).
    let unset: String?

    var body: some View {
        Picker(title, selection: Binding(get: { tag(place) }, set: { place = make($0) })) {
            if let unset { Text(unset).tag("") }
            Text("My Tunnels").tag("tunnel")
            ForEach(model.config.routers) { r in
                if r.key != router?.key {
                    Text("Via \(PlaceText.title(r))").tag("via:" + r.key)
                }
            }
            if place.kind == .via, model.config.savedRouter(key: place.via ?? "") == nil {
                Text("Via a Router Not Saved Here").tag(tag(place))
            }
            Text("Directly").tag("direct")
            Text("Blocked").tag("block")
            if router != nil {
                Text("Router Decides").tag("router_decides")
                Text("One of the Router's Policies").tag("router_policy")
            }
        }
        if place.kind == .routerPolicy, let router {
            Picker("Router's Policy", selection: Binding(get: { place.routerPolicy ?? "" },
                                                         set: { place.choose(routerPolicy: $0.isEmpty ? nil : $0) })) {
                Text("Choose…").tag("")
                ForEach(offered(router, keeping: place.routerPolicy), id: \.self) { Text($0).tag($0) }
            }
            if let why = nothingOffered(router) {
                Label(why, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            tunnelPicker(model.status?.home?.offered(place, at: router.key))
        }
        if place.kind == .via, let router = model.config.savedRouter(key: place.via ?? ""), router.tunnel == nil {
            Label("This router has no tunnel of \(model.here) yet: choose one for it under \(model.computer == nil ? tr("Settings, ") : "")Routers.",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.caption)
        }
    }

    /// The tunnel of the router's policy, when the router lets devices pick.
    /// here: that policy now, nil away from the router.
    @ViewBuilder private func tunnelPicker(_ here: RouterPolicy?) -> some View {
        let choices = here?.choices ?? []
        if !choices.isEmpty || place.routerTunnel != nil {
            let picked = here?.choice(place.routerTunnel)
            Picker("Tunnel", selection: Binding(get: { place.routerTunnel ?? "" },
                                                set: { place.routerTunnel = $0.isEmpty ? nil : $0 })) {
                Text(verbatim: here?.activeLabel.map { tr("Automatic (now \($0))") } ?? tr("Automatic")).tag("")
                ForEach(choices) { Text(verbatim: $0.label).tag($0.tunnel) }
                if let t = place.routerTunnel, picked == nil { Text(verbatim: Tunnel.routerLabel(id: t)).tag(t) }
            }
            if place.routerTunnel != nil, here != nil, picked?.usable != true {
                Label(picked == nil ? tr("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                    : tr("This tunnel cannot be used now. The router's policy chooses another one until it works again."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
        }
    }

    private func tag(_ p: Place) -> String {
        switch p.kind {
        case .via: return "via:" + (p.via ?? "")
        case nil: return ""
        case let k?: return k.rawValue
        }
    }

    private func make(_ tag: String) -> Place {
        if tag.isEmpty { return Place() }
        if tag.hasPrefix("via:") { return Place(action: .via, via: String(tag.dropFirst(4))) }
        let kind = PlaceAction(rawValue: tag) ?? .tunnel
        guard kind == .routerPolicy else { return Place(action: kind) }
        return Place(action: kind, routerPolicy: place.routerPolicy, routerTunnel: place.routerTunnel)
    }

    /// What a saved router offers; nil: not known yet.
    private func known(_ r: RouterLink) -> [String]? {
        guard let status = model.status else { return r.offered }
        return status.offered(by: r)
    }

    /// Why there is no policy to choose (nil: there is one).
    private func nothingOffered(_ r: RouterLink) -> String? {
        guard offered(r, keeping: nil).isEmpty, !model.config.routers.isEmpty else { return nil }
        let seen = r.key.isEmpty ? model.config.routers.allSatisfy { known($0) != nil } : known(r) != nil
        return seen
            ? tr("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
            : tr("This router's policies show here once \(model.here) has been on its network with Snake on, or has reached it through the tunnel to it.")
    }

    /// The router's policies: live when this device is on its network, else as last seen.
    private func offered(_ r: RouterLink, keeping chosen: String?) -> [String] {
        // An empty key: any saved router.
        var names = r.key.isEmpty
            ? model.status?.offered(byAnyOf: model.config.routers) ?? []
            : known(r) ?? []
        if let chosen, !chosen.isEmpty, !names.contains(chosen) { names.append(chosen) }
        return names
    }
}

/// The rules of a policy as the core reads them, line by line.
struct RulesPreview: View {
    let lines: [PolicyRules.Line]

    var body: some View {
        let shown = lines.filter { $0.kind != .blank && $0.kind != .comment }
        ForEach(shown, id: \.number) { line in
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: label(line.kind))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(line.problem == nil ? Color.secondary : Color.red)
                    Text(verbatim: line.value)
                        .font(.callout.monospaced())
                }
                if let problem = line.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if line.kind == .app || line.kind == .leftOut {
                    Text("App rules never match on \(deviceName).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func label(_ k: PolicyRules.Kind) -> String {
        switch k {
        case .app: return "app"
        case .leftOut: return tr("left out")
        case .site: return "site"
        case .asn: return "network"
        case .address: return "address"
        case .comment: return "comment"
        case .blank: return ""
        }
    }
}
