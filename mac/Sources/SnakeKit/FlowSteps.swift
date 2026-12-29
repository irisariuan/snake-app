import Foundation

/// One step of a connection on its way: the app, the policy that decided,
/// the way it went, the site.
public struct FlowStep: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case fine, slow, failed
        /// The connection did not come this far, or nobody knows that it did.
        case notReached
    }

    public let symbol: String
    public let title: String
    public var detail: String?
    public var state = State.fine
}

extension FlowRecord {
    private var hasFailed: Bool { error?.isEmpty == false }

    /// went, symbol: the way it went as the list says it.
    public func steps(went: String, symbol: String) -> [FlowStep] {
        let app = FlowStep(symbol: "macwindow", title: self.app.shownName.isEmpty ? tr("Unknown") : self.app.shownName, detail: self.app.shownDetail)
        let policy = verdict.policyName.flatMap { $0.isEmpty ? nil : $0 }
        let decision = FlowStep(symbol: "arrow.triangle.branch", title: policy.map { tr("Policy “\($0)”") } ?? tr("No Policy"), detail: matchText)
        let way = FlowStep(symbol: symbol, title: went, state: hasFailed ? .failed : hasNoAnswer ? .slow : .fine)
        let arrived = !hasFailed && via != "block" && !isAbandoned && !hasNoAnswer
        var end = [String]()
        if isLookup {
            end += shownAnswers
        } else if name?.isEmpty == false {
            end.append(dst)
        }
        if arrived, let took = tookText { end.append(tr("Answered in \(took)")) }
        let site = FlowStep(symbol: isLookup ? "magnifyingglass" : "globe",
                            title: isLookup ? tr("DNS server \(dst)") : shownSite,
                            detail: end.isEmpty ? nil : end.joined(separator: "\n"),
                            state: arrived ? .fine : .notReached)
        return [app, decision, way, site]
    }

    /// The name asked for, or the address without one. Names come from outside.
    public var shownSite: String { name.flatMap { $0.isEmpty ? nil : $0.escapingControls } ?? dst }
    public var shownAnswers: [String] { (answers ?? []).map(\.escapingControls) }

    /// What of the policy took it.
    private var matchText: String? {
        guard verdict.matched, let rule = verdict.shownRule else { return nil }
        return switch rule {
        case "app": tr("Matches the app")
        case "all": tr("Takes all traffic")
        default: tr("Rule: \(rule)")
        }
    }
}

extension Verdict {
    /// The rule that matched. It can come from a list of someone else's.
    public var shownRule: String? { rule.flatMap { $0.isEmpty ? nil : $0.escapingControls } }
}

extension AppInfo {
    /// The app a connection is listed under, as a file: the one it was made for.
    var shownBundle: String? {
        let name = shownName
        return (owners.first { Self.name(of: $0) == name } ?? path).map(Self.bundle(of:))
    }
}
