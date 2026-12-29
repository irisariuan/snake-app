import SnakeKit

/// How the Activity page says which way a connection or lookup went, in its
/// list and in its details.
extension AppModel {
    func went(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return tr("Failed: \(said(error))") }
        // Apps try several addresses at once and drop the slower tries
        // (Happy Eyeballs, RFC 8305): not a failure.
        if r.isAbandoned { return tr("Not Used: the App Connected Another Way") }
        if r.isLookup {
            switch r.via {
            case "direct":
                // At home the router resolves for a policy it carries;
                // for a blocked app the connection is what gets refused.
                switch r.verdict.action {
                case "router":
                    // The lookup goes out as usual; the router carries the
                    // app's connections through its policy's tunnel.
                    let carrier = r.verdict.routerPolicy.map { tr("the Router’s “\($0)”") } ?? tr("the Router")
                    return tr("Asked Directly · App Protected by \(carrier)")
                case "block": return tr("Asked Directly, Connections Blocked")
                default: return tr("Asked Directly")
                }
            case "block": return tr("Answered \"No Such Name\"")
            default: return tr("Asked Through \(tunnelName(r.via))")
            }
        }
        // Opened, asked, and nothing came back: said first, with the way
        // it went, because a row that only names its way reads as "worked".
        let silent = r.hasNoAnswer ? tr("No Answer · ") : ""
        // The helper's phrase, the same as the policy list's.
        if let way = PolicyWayText.went(r) { return r.via == "block" ? way : silent + way }
        switch r.via {
        case "direct": return silent + tr("Directly")
        case "block": return tr("Blocked")
        default:
            // At home: handed to a policy of the router ("router:<name>").
            if r.via.hasPrefix("router:") { return silent + tr("By the Router's \(r.via.dropFirst(7))") }
            return silent + tr("Through \(tunnelName(r.via))")
        }
    }

    func symbol(_ r: FlowRecord) -> String {
        if let error = r.error, !error.isEmpty { return "exclamationmark.triangle" }
        if r.isAbandoned { return "arrow.uturn.backward" }
        if r.hasNoAnswer { return "hourglass" }
        if r.isLookup {
            if r.via == "block" { return "nosign" }
            // Protected by the router: the same lock as a tunnel.
            if r.verdict.action == "router" { return "lock.shield" }
            return "text.magnifyingglass"
        }
        switch r.via {
        case "direct": return "arrow.right"
        case "block": return "nosign"
        default: return "lock.shield"
        }
    }
}
