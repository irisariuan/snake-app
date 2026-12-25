#if canImport(SwiftUI)
import SwiftUI

/// Which of its tunnels a policy uses first (Policy.selection), the same on
/// the Mac and the iPhone.
public struct TunnelChoice: View {
    @Binding private var policy: Policy
    /// The helper measures downloads.
    private let speeds: Bool

    /// status: of the Snake that runs the policy; nil: not known yet.
    public init(policy: Binding<Policy>, status: HelperStatus?) {
        _policy = policy
        speeds = status?.knows("selection_speed") ?? true
    }

    public var body: some View {
        Picker("Use First", selection: $policy.useFirst) {
            Text("The Top One").tag("")
            Text("Fastest to Answer").tag("latency")
            // Also there when it is chosen already, so that it shows.
            if speeds || policy.useFirst == "speed" { Text("Fastest to Download").tag("speed") }
            if speeds || policy.useFirst == "balanced" { Text("Both Together").tag("balanced") }
        }
    }

    /// What the choice means, for the footer. listed: its tunnels are shown
    /// above, in their order.
    public static func note(_ policy: Policy, status: HelperStatus?, listed: Bool = true) -> String {
        guard status?.knows("selection") ?? true else { return tr("The Snake that runs the policies is older and would not keep this. Update it first.") }
        let text: String = switch policy.useFirst {
        case "latency": tr("The tunnel that answers fastest is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake opens a connection through each every 2 minutes while you use them.")
        case "speed": tr("The tunnel with the fastest downloads is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used.")
        case "balanced": tr("The tunnel that is best at both, a fast answer and fast downloads, is tried first, then the others from the top. It changes only for one that is clearly better, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used.")
        case "" where listed: tr("The tunnels are tried in the order above.")
        default: "" // a word of a newer app
        }
        let speeds = status?.knows("selection_speed") ?? true
        return [text, speeds ? "" : tr("To choose by download speed, update the Snake that runs the policies.")].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
#endif
