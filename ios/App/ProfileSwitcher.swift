import SnakeMobile
import SwiftUI

/// The profile switcher at the top of the Policies list, the iPhone's
/// counterpart of the Mac's account-switcher-like menu at the bottom of
/// its sidebar (the iPhone has a tab bar, no sidebar).
///
/// A pop-up button: a flat list of mutually exclusive choices whose
/// button shows the current one (HIG, Pop-up buttons). In a list row
/// that is a Picker with the menu style. Switching shows at once; the
/// policy switches below follow, and a refused switch comes back with
/// the reason (AppModel.pickProfile).
struct ProfileSwitcher: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = model.config
        if c.profiles.isEmpty {
            LabeledContent {
                Text("Every Policy")
            } label: {
                Label("Profile", systemImage: "person.crop.circle")
            }
        } else {
            Picker(selection: Binding(get: { c.profilePick }, set: { model.pickProfile($0) })) {
                Text(automaticTitle).tag(Int?.none)
                Divider()
                ForEach(c.profiles) { p in
                    Text(p.name).tag(Int?.some(p.id))
                }
            } label: {
                Label {
                    Text("Profile")
                    Text(c.profilePick != nil ? tr("Picked by hand") : tr("Automatically"))
                } icon: {
                    Image(systemName: "person.crop.circle")
                }
            } currentValueLabel: {
                Text(running?.name ?? tr("Every Policy"))
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("profile-switcher")
        }
    }

    private var running: Profile? {
        model.shownProfile.flatMap { id in model.config.profiles.first { $0.id == id } }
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
