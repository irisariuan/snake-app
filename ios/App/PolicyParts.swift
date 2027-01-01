import SnakeMobile
import SwiftUI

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
        case .hiss: return "rule"
        }
    }
}
