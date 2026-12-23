import AppMatch
import NetworkExtension

/// The filter: sees every connection with its app and allows all of
/// them. It may write nothing itself (Apple's sandbox), so it has the
/// system hand each connection to the helper, FilterControlProvider.
/// https://developer.apple.com/documentation/networkextension/content-filter-providers
final class FilterDataProvider: NEFilterDataProvider {
    private var mode = LabMode.report

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        let name = filterConfiguration.vendorConfiguration?[Lab.modeKey] as? String
        mode = name.flatMap(LabMode.init) ?? .report
        completionHandler(nil)
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let verdict: NEFilterNewFlowVerdict
        switch mode {
        case .askAtOpen:
            return .needRules()
        case .askAtData where flow is NEFilterSocketFlow:
            verdict = .filterDataVerdict(withFilterInbound: false, peekInboundBytes: 0,
                                         filterOutbound: true, peekOutboundBytes: 1)
        case .askAtData, .report:
            verdict = .allow()
        }
        verdict.shouldReport = true
        return verdict
    }

    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        .needRules()
    }

    override func handleOutboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict { .allow() }
    override func handleInboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict { .allow() }
    override func handleInboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict { .allow() }
}
