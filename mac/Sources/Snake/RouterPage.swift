import SnakeKit
import SwiftUI

/// Connected mode: on the home network the router carries the traffic
/// and this Mac only tells it which of its policies a connection
/// follows. The router never gives its tunnel keys to the Mac.
struct RouterPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let s = model.status {
                Form {
                    Section {
                        Picker("This Mac Works", selection: mode) {
                            Text("Alone (Isolated)").tag(Mode.isolated)
                            Text("With My Router (Connected)").tag(Mode.connected)
                        }
                    } header: {
                        Text("Mode")
                    } footer: {
                        Text("Alone: this Mac uses its own tunnels everywhere. With my router: at home the router carries the traffic and this Mac tells it which policy each connection follows; away from home this Mac uses its own tunnels.")
                    }
                    if s.mode == Mode.connected {
                        if let home = s.home {
                            router(home)
                        } else {
                            Section {
                                Text("This helper is too old for connected mode. Reinstall it on the Helper page.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                HelperMissing()
            }
        }
        .navigationTitle("Router")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Look Again", systemImage: "arrow.clockwise") { model.checkHome() }
                    .disabled(model.status?.mode != Mode.connected)
            }
        }
    }

    @ViewBuilder
    private func router(_ home: HomeStatus) -> some View {
        Section {
            LabeledContent("State", value: Self.state(home))
            if let address = home.router {
                LabeledContent("Router", value: address)
            }
            if let fingerprint = home.fingerprint {
                LabeledContent("Key Fingerprint") { Text(fingerprint).monospaced() }
            }
            if let version = home.version {
                LabeledContent("Snake Version", value: version)
            }
            if home.state == HomeStatus.home {
                LabeledContent("Connections Are Handed Over", value: Self.marking(home.marking))
            }
            if home.state == HomeStatus.found, let key = home.key {
                Button(model.config.router == nil ? "Use This Router as Home" : "Replace My Home Router with This One") {
                    var c = model.config
                    c.router = RouterLink(key: key, name: c.router?.name, port: c.router?.port)
                    model.apply(c)
                }
            }
            if model.config.router != nil {
                Button("Forget My Home Router", role: .destructive) {
                    var c = model.config
                    c.router = nil
                    model.apply(c)
                }
            }
        } header: {
            Text("Home Router")
        } footer: {
            Text(Self.advice(home, saved: model.config.router != nil))
        }
        if home.state != HomeStatus.away {
            Section {
                if home.policies.isEmpty {
                    Text("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the snake app on devices\".")
                        .foregroundStyle(.secondary)
                }
                ForEach(home.policies) { p in
                    LabeledContent {
                        Text(p.tunnels.isEmpty ? "No tunnel" : p.tunnels.joined(separator: ", then "))
                    } label: {
                        Label(p.name, systemImage: p.restricted == true ? "lock" : "arrow.triangle.branch")
                    }
                }
            } header: {
                Text("Offered by the Router")
            } footer: {
                Text("Choose one of these in a policy on the Policies page. The traffic of that policy then follows it at home.")
            }
        }
        if !home.missing.isEmpty {
            Section("Chosen Here but Not Offered") {
                ForEach(home.missing, id: \.self) { name in
                    Label(name, systemImage: "exclamationmark.triangle")
                }
                Text("Policies that name these follow their kill switch at home: blocked when it is on, sent out without a tunnel when it is off.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mode: Binding<String> {
        Binding(
            get: { model.config.mode == Mode.connected ? Mode.connected : Mode.isolated },
            set: { new in
                var c = model.config
                c.mode = new
                model.apply(c)
            })
    }

    static func state(_ home: HomeStatus) -> String {
        switch home.state {
        case HomeStatus.home: return "At Home"
        case HomeStatus.found: return "A Snake Router Is Here"
        case HomeStatus.away: return "Away from Home"
        default: return "Off"
        }
    }

    static func marking(_ marking: String?) -> String {
        switch marking {
        case "tag": return "By a Tag on the Packets"
        case "register": return "By Telling the Router"
        default: return "Not Possible Here"
        }
    }

    static func advice(_ home: HomeStatus, saved: Bool) -> String {
        switch home.state {
        case HomeStatus.home:
            if home.marking == nil {
                return "The router answers, but neither way of handing over connections works on this network."
            }
            return "This network is home. The Mac's own tunnels rest; the router carries the traffic."
        case HomeStatus.found:
            return saved
                ? "This router is not the one saved as home, so this Mac works alone here. Compare the fingerprint with the one in the router's policy editor (under \"Offer to the snake app on devices\") before you replace it."
                : "Compare the fingerprint with the one in the router's policy editor (under \"Offer to the snake app on devices\"), then choose this router as home. Nothing else is needed to pair."
        default:
            let why = home.error.map { " (\($0))" } ?? ""
            return "No home router on this network\(why). This Mac uses its own tunnels."
        }
    }
}
