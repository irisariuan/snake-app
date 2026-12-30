#if canImport(SwiftUI)
import SwiftUI

/// The pages for the Activity page, read while it is open.
@MainActor @Observable
public final class BrowserPagesState {
    public private(set) var list = BrowserPages()
    /// Counts what the person did: an answer asked for before is dropped.
    @ObservationIgnored private var turn = 0

    public init() {}

    /// The browser adds its own requests to live traffic.
    public var full: Bool { list.full == true }

    func read(_ helper: any HelperAPI) async {
        let mine = turn
        // A failed one is asked again soon; the list of connections says why.
        guard let new = try? await helper.browserPages(), mine == turn, !Task.isCancelled else { return }
        if new != list { list = new }
    }

    /// Empties the list at once. Returns why it stays.
    func clear(_ helper: any HelperAPI) async -> String? {
        turn += 1
        let was = list
        list.pages = []
        defer { turn += 1 }
        do {
            list = try await helper.clearBrowserPages()
            return nil
        } catch {
            list = was
            return error.localizedDescription
        }
    }
}

extension View {
    /// Reads the pages every two seconds while the page is open and `when` holds.
    public func followsBrowserPages(_ state: BrowserPagesState, _ helper: any HelperAPI, when: Bool) -> some View {
        modifier(FollowsBrowserPages(state: state, helper: helper, when: when))
    }
}

private struct FollowsBrowserPages: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.seenWindow) private var seen
    let state: BrowserPagesState
    let helper: any HelperAPI
    let when: Bool

    func body(content: Content) -> some View {
        content.task(id: when && phase != .background) {
            guard when, phase != .background else { return }
            while !Task.isCancelled {
                await state.read(helper)
                await seen.pause(.seconds(2))
            }
        }
    }
}

/// The row above the list of connections that opens the pages.
public struct BrowserPagesRow: View {
    private let state: BrowserPagesState
    private let open: () -> Void

    public init(state: BrowserPagesState, open: @escaping () -> Void) {
        self.state = state
        self.open = open
    }

    public var body: some View {
        Button(action: open) {
            HStack {
                Label("Pages in Your Browser", systemImage: "globe")
                Spacer(minLength: 8)
                Text(verbatim: "\(state.list.pages.count)").foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }
}

/// The pages the browser told of, and the servers of each. `rules` is what can
/// be done with a server's site: the app opens the policy.
public struct BrowserPagesView<Rules: View>: View {
    @Environment(\.dismiss) private var dismiss
    private let state: BrowserPagesState
    private let helper: any HelperAPI
    private let rules: (FlowRecord) -> Rules
    @State private var problem: String?

    public init(state: BrowserPagesState, helper: any HelperAPI, @ViewBuilder rules: @escaping (FlowRecord) -> Rules) {
        self.state = state
        self.helper = helper
        self.rules = rules
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(state.list.pages) { page in
                        NavigationLink {
                            BrowserPageForm(page: page, helper: helper, rules: rules) { dismiss() }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: page.page)
                                Text(page.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("Snake's browser extension tells what pages load. Snake keeps it in memory, on this device only. You switch it off in the extension.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Complaint(problem.map { said($0) })
            }
            .formStyle(.grouped)
            .overlay {
                if state.list.pages.isEmpty { ContentUnavailableView("No Pages", systemImage: "globe") }
            }
            .navigationTitle(tr("Pages in Your Browser"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { Task { problem = await state.clear(helper) } }
                        .disabled(state.list.pages.isEmpty)
                        .accessibilityLabel(tr("Clear the pages"))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 420, idealHeight: 560)
        #endif
    }
}

/// One page with its servers, which follows what the browser tells.
private struct BrowserPageForm<Rules: View>: View {
    @Environment(\.seenWindow) private var seen
    @State var page: BrowserPage
    let helper: any HelperAPI
    let rules: (FlowRecord) -> Rules
    /// Closes the whole sheet: this page's own dismiss only goes back.
    let done: () -> Void
    @State private var problem: String?

    var body: some View {
        Form {
            Complaint(problem.map { said($0) })
            Section {
                ForEach(page.asked ?? []) { server in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: server.name).textSelection(.enabled)
                            Spacer(minLength: 8)
                            Text(verbatim: "\(server.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                .accessibilityLabel(server.count == 1 ? tr("1 request") : tr("\(server.count) requests"))
                        }
                        Label(server.way, systemImage: symbol(server)).font(.caption).foregroundStyle(.secondary)
                        if let why = server.problem {
                            Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                        }
                        rules(server.record(of: page)).font(.caption).buttonStyle(.borderless)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Servers")
            } footer: {
                Text("Each server with how your browser's connections to it go now, and how many requests the page made.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(page.page)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
        }
        .task {
            while !Task.isCancelled {
                do {
                    let new = try await helper.browserPage(page.id)
                    if new != page { page = new }
                    problem = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = error.localizedDescription
                }
                await seen.pause(.seconds(2))
            }
        }
    }

    private func symbol(_ s: BrowserServer) -> String {
        switch s.state {
        case "block": "nosign"
        case "direct": "arrow.right"
        case "paused", "off": "pause"
        case "connecting": "hourglass"
        default: "lock.shield"
        }
    }
}
#endif
