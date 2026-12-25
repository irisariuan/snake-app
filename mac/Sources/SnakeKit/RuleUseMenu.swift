import SwiftUI

/// "Add github.com to…": the policies that can take a connection's rule, a
/// new one, and the rule to copy.
public struct UseInPolicy: View {
    let record: FlowRecord
    let config: ClientConfig
    let profile: Int?
    /// New policies intercept the sites that need it.
    let intercepts: Bool
    /// The policies can be changed now.
    let ready: Bool
    let copy: (String) -> Void
    let open: (RuleUse) -> Void

    public init(record: FlowRecord, config: ClientConfig, profile: Int?, intercepts: Bool, ready: Bool,
                copy: @escaping (String) -> Void, open: @escaping (RuleUse) -> Void) {
        self.record = record
        self.config = config
        self.profile = profile
        self.intercepts = intercepts
        self.ready = ready
        self.copy = copy
        self.open = open
    }

    public var body: some View {
        ForEach(record.rules) { rule in
            if record.canChangePolicies {
                Menu(tr("Add \(rule.subject) to…"), systemImage: "arrow.triangle.branch") {
                    Choices(rule: rule, menu: self)
                }
            } else {
                Button(tr("Copy Rule for \(rule.subject)"), systemImage: "doc.on.doc") { copy(rule.text) }
            }
        }
    }

    /// A view of its own: it is worked out once the menu needs it.
    private struct Choices: View {
        let rule: RecordRule
        let menu: UseInPolicy

        var body: some View {
            let taker = menu.record.verdict.policy
            Group {
                ForEach(menu.config.uses(of: rule, all: menu.record.rules, taker: taker, profile: menu.profile)) { use in
                    Button(use.policy.name.isEmpty ? tr("Unnamed") : use.policy.name) { menu.open(use) }
                }
                Divider()
                Button("New Policy…") {
                    menu.open(menu.config.newUse(of: rule, all: menu.record.rules, taker: taker, profile: menu.profile,
                                               intercepts: menu.intercepts))
                }
            }
            .disabled(!menu.ready)
            Button("Copy Rule") { menu.copy(rule.text) }
        }
    }
}

/// Under it.
public struct UseInPolicyNote: View {
    let record: FlowRecord

    public init(record: FlowRecord) { self.record = record }

    public var body: some View {
        if record.canChangePolicies {
            Text("The policy opens with the rule added. Nothing changes until you save it.")
        }
    }
}
