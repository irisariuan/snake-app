using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The profile switcher at the bottom of the navigation pane, like an
/// account switcher: it names the running profile and opens a menu to
/// pick another, or Automatically (the router of the network chooses),
/// and to manage profiles.
///
/// Microsoft's docs it follows (MicrosoftDocs/winapps-winrt-api):
/// NavigationView.PaneFooter takes any content (not NavigationViewItems,
/// which would not take part in selection); DropDownButton shows a
/// chevron and opens its Flyout; RadioMenuFlyoutItem with one GroupName
/// marks the one chosen profile. The pick shows at once; the policy
/// switches follow (AppModel.PickProfile), and a refusal comes back
/// with the reason.
public sealed class ProfileSwitcher : DropDownButton
{
    private readonly AppModel model;
    private readonly Action manage;
    private readonly TextBlock title = new();
    private readonly TextBlock detail = Ui.Note("");

    public ProfileSwitcher(AppModel model, Action manage)
    {
        this.model = model;
        this.manage = manage;
        HorizontalAlignment = HorizontalAlignment.Stretch;
        HorizontalContentAlignment = HorizontalAlignment.Left;
        Margin = new Thickness(8, 4, 8, 8);
        Padding = new Thickness(8, 6, 8, 6);
        var text = new StackPanel { Spacing = 0 };
        text.Children.Add(title);
        text.Children.Add(detail);
        Content = Ui.Lead(Ui.Icon("", 20), text);
        AutomationProperties.SetAutomationId(this, "profile-switcher");
        ToolTipService.SetToolTip(this, Tr.T("Switch profile"));
        var menu = new MenuFlyout();
        // Built when it opens, so it always lists the profiles as they are.
        menu.Opening += (_, _) => Fill(menu);
        Flyout = menu;
        model.Changed += Update;
        Update();
    }

    private void Update()
    {
        var c = model.Config;
        var shown = c.ShownProfile(model.Status);
        var running = c.Profiles.FirstOrDefault(p => p.Id == shown);
        title.Text = running?.Name ?? (c.Profiles.Count == 0 ? Tr.T("No profile") : Tr.T("Every policy"));
        detail.Text = c.Profiles.Count == 0 ? Tr.T("Every policy runs") : c.ProfilePick is not null ? Tr.T("Picked by hand") : Tr.T("Automatically");
        IsEnabled = model.Loaded;
        AutomationProperties.SetName(this, Tr.F($"Profile: {title.Text}, {detail.Text}"));
    }

    private void Fill(MenuFlyout menu)
    {
        menu.Items.Clear();
        var c = model.Config;
        if (c.Profiles.Count > 0)
        {
            var auto = c.Copy();
            auto.ProfilePick = null;
            var autoName = auto.ProfileAt(model.Status.HomeRouterKey()).profile?.Name ?? Tr.T("every policy");
            menu.Items.Add(Choice(Tr.F($"Automatically ({autoName})"), c.ProfilePick is null || c.Profiles.All(p => p.Id != c.ProfilePick), null));
            menu.Items.Add(new MenuFlyoutSeparator());
            foreach (var p in c.Profiles) menu.Items.Add(Choice(p.Name.Length > 0 ? p.Name : Tr.F($"Profile {p.Id}"), c.ProfilePick == p.Id, p.Id));
            menu.Items.Add(new MenuFlyoutSeparator());
        }
        var open = new MenuFlyoutItem { Text = c.Profiles.Count == 0 ? Tr.T("Add a profile") : Tr.T("Manage profiles") };
        open.Click += (_, _) => manage();
        menu.Items.Add(open);
    }

    private RadioMenuFlyoutItem Choice(string text, bool picked, int? id)
    {
        var item = new RadioMenuFlyoutItem { Text = text, GroupName = "profile", IsChecked = picked };
        item.Click += async (_, _) =>
        {
            // Undone with a refused change before it: that one's message already said so.
            if (await model.PickProfile(id) is { } problem && problem != AppModel.UndoneWithEarlier)
                await Ui.Tell(XamlRoot, Tr.T("Could not switch profile"), problem);
        };
        return item;
    }
}
