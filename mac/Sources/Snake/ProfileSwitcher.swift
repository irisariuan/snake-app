import SnakeKit
import SwiftUI

/// The profile switcher at the bottom of the sidebar, like an account
/// switcher: it names the profile running now and opens a menu to pick
/// another, or to let the router of the network choose (Automatically).
///
/// Apple's guidance it follows:
/// - HIG, Sidebars (macOS): "Avoid putting critical information or
///   actions at the bottom of a sidebar", since a window's bottom edge
///   can be hidden. So this is a shortcut only: the Profiles page and
///   Shortcuts still switch profiles.
/// - HIG, Pop-up buttons: a flat list of mutually exclusive choices
///   whose button shows the current one. The choices are an inline
///   picker inside the menu, so they get check marks; the menu also
///   holds an action (Manage Profiles), which HIG, Pull-down buttons,
///   says belongs in a menu rather than a pop-up button.
/// - SwiftUI safeAreaBar(edge:): a custom bar under the sidebar list
///   that insets it and keeps its scroll edge effect (macOS 26).
struct ProfileSwitcher: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = model.config
        Menu {
            if c.profiles.isEmpty {
                Text("No profiles yet: every policy runs.")
            } else {
                Picker("Profile", selection: Binding(get: { c.profilePick }, set: { model.pickProfile($0) })) {
                    Text(automaticTitle).tag(Int?.none)
                    Divider()
                    ForEach(c.profiles) { p in
                        Text(p.name).tag(Int?.some(p.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
            Button(c.profiles.isEmpty ? tr("Add a Profile…") : tr("Manage Profiles…")) { model.page = .profiles }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .disabled(model.status == nil)
        .help("Switch Profile")
        .accessibilityLabel("Profile: \(title), \(subtitle)")
        .accessibilityIdentifier("profile-switcher")
    }

    /// The profile running now.
    private var running: Profile? {
        model.shownProfile.flatMap { id in model.config.profiles.first { $0.id == id } }
    }

    private var title: String {
        running?.name ?? (model.config.profiles.isEmpty ? tr("No Profile") : tr("Every Policy"))
    }

    private var subtitle: String {
        if model.config.profiles.isEmpty { return tr("Every policy runs") }
        if model.config.profilePick != nil { return tr("Picked by hand") }
        return tr("Automatically")
    }

    /// "Automatically", with the profile it would run here now.
    private var automaticTitle: String {
        var auto = model.config
        auto.profilePick = nil
        if let p = auto.profileAt(router: model.homeRouterKey) {
            return tr("Automatically (\(p.name))")
        }
        return tr("Automatically (Every Policy)")
    }
}
