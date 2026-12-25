import SnakeKit
import SwiftUI

/// A line of the sidebar: a page, or pages that belong together and have
/// one place, with tabs above them.
enum SidebarPlace: String, CaseIterable, Identifiable {
    case overview, activity, policies, profiles, tunnels, library, devices, diagnostics

    var id: Self { self }

    var pages: [Page] {
        switch self {
        case .overview: [.overview]
        case .activity: [.activity]
        // What every policy starts from is next to the policies.
        case .policies: [.policies, .allApps]
        case .profiles: [.profiles]
        case .tunnels: [.tunnels]
        case .library: [.lists, .extensions]
        case .devices: [.router, .server, .computers]
        case .diagnostics: [.diagnostics, .helper]
        }
    }

    var title: String {
        switch self {
        case .library: tr("Library")
        case .devices: tr("Devices")
        default: pages[0].title
        }
    }

    var symbol: String {
        switch self {
        case .library: "books.vertical"
        case .devices: "laptopcomputer.and.iphone"
        default: pages[0].symbol
        }
    }

    static func of(_ page: Page) -> SidebarPlace { allCases.first { $0.pages.contains(page) } ?? .overview }
}

/// The sidebar's list. A place opens at the page that was open there last.
struct SidebarList: View {
    @Environment(AppModel.self) private var model
    @State private var last: [SidebarPlace: Page] = [:]

    var body: some View {
        List(selection: Binding<SidebarPlace?>(get: { SidebarPlace.of(model.page ?? .overview) }, set: { if let place = $0 { open(place) } })) {
            rows([.overview, .activity])
            Section("Routing") { rows([.policies, .profiles, .tunnels, .library]) }
            Section("Network") { rows([.devices, .diagnostics]) }
        }
        .onChange(of: model.page, initial: true) { if let page = model.page { last[SidebarPlace.of(page)] = page } }
    }

    private func rows(_ places: [SidebarPlace]) -> some View {
        ForEach(places) { place in
            Label(place.title, systemImage: place.symbol)
                .badge(place.pages.contains(.helper) && model.helperUpdate ? Text("Update") : nil)
        }
    }

    private func open(_ place: SidebarPlace) {
        guard SidebarPlace.of(model.page ?? .overview) != place else { return }
        // The mark in the sidebar is about the helper.
        model.page = place.pages.contains(.helper) && model.helperUpdate ? .helper : last[place] ?? place.pages[0]
    }
}

extension View {
    /// Tabs above a page that shares its place in the sidebar.
    @ViewBuilder func pageTabs(_ page: Binding<Page?>) -> some View {
        let pages = SidebarPlace.of(page.wrappedValue ?? .overview).pages
        if pages.count > 1 {
            safeAreaBar(edge: .top) {
                Picker("Page", selection: page) {
                    ForEach(pages) { Text($0.title).tag(Page?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.vertical, 6)
            }
        } else {
            self
        }
    }
}
