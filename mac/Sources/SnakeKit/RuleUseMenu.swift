import SwiftUI

/// "Add github.com to…": the policies that can take a connection's rule, a
/// new one, and the rule to copy.
public struct UseInPolicy: View {
    let record: FlowRecord
    let config: ClientConfig
    let profile: Int?
    /// New policies intercept the sites that need it.
    let intercepts: Bool
    let copy: (String) -> Void
    let open: (RuleUse) -> Void

    public init(record: FlowRecord, config: ClientConfig, profile: Int?, intercepts: Bool,
                copy: @escaping (String) -> Void, open: @escaping (RuleUse) -> Void) {
        self.record = record
        self.config = config
        self.profile = profile
        self.intercepts = intercepts
        self.copy = copy
        self.open = open
    }

    public var body: some View {
        ForEach(record.rules) { rule in
            Menu(tr("Add \(rule.subject) to…"), systemImage: "arrow.triangle.branch") {
                ForEach(config.uses(of: rule, taker: record.verdict.policy, profile: profile)) { use in
                    Button(use.policy.name.isEmpty ? tr("Unnamed") : use.policy.name) { open(use) }
                }
                Divider()
                Button("New Policy…") { open(config.newUse(of: rule, taker: record.verdict.policy, intercepts: intercepts)) }
                Button("Copy Rule") { copy(rule.text) }
            }
        }
    }
}
