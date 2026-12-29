using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The tunnels that this computer shares with the person's other devices
/// (SnakeKit/SyncTunnels.cs).
public sealed partial class SyncPage
{
    /// Shown here and in the comparison (Key).
    private List<Missing> Lacks => [.. Model.Config.MissingTunnels().Where(m => !Model.Replaced.ContainsKey(m.Id()))];

    private void Tunnels(StackPanel page, SyncView v)
    {
        var t = v.Tunnels;
        page.Children.Add(Ui.Heading(Tr.T("Tunnels")));
        page.Children.Add(Ui.Card(Switched(Tr.T("Sync saved tunnels"), Tr.T("Brings the tunnels that are saved for all devices to this one, with their keys, user names and passwords. The home device cannot read them. Most servers let a key be used by one device at a time: two devices that use the same tunnel at once can cut each other off. A device that has its own tunnel of the same name keeps it."),
            t.On, on => _ = on ? Change(Model.ShareTunnels(true)) : LeaveTunnels())));
        if (t.Problem.Length > 0) page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Needs attention"), Shown(t.Problem)));
        var tunnels = Model.Config.Tunnels;
        if (t.On && tunnels.Count > 0)
        {
            page.Children.Add(Ui.Heading(Tr.T("Save for all devices")));
            page.Children.Add(Ui.Card([.. tunnels.Select(x => SavedRow(x.Id, x.Label.ControlsShown(), t.IsSaved(x.Id)))]));
            page.Children.Add(Ui.Note(Tr.T("A tunnel that is not saved stays on this device. Your other devices see only its name, and only in exits that sync all tunnels. One that you switch off is taken out, and every device keeps what it has.")));
        }
        var lacks = Lacks;
        if (lacks.Count == 0) return;
        page.Children.Add(Ui.Heading(Tr.T("Tunnels not on this device")));
        page.Children.Add(Ui.Card([.. lacks.Select(m => LackRow(m.Id(), (m.Name ?? "").ControlsShown(), [.. tunnels.Select(x => (x.Id, x.Label.ControlsShown()))]))]));
        page.Children.Add(Ui.Note(t.On
            ? Tr.T("Your policies use these tunnels of your other devices. Save one for all devices on the device that has it, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")
            : Tr.T("Your policies use these tunnels of your other devices. Switch on \u201cSync saved tunnels\u201d to get those that are saved for all devices, or choose one of this device to use in its place. Until then, traffic with no other tunnel is blocked and never goes out directly.")));
    }

    private Grid SavedRow(string id, string label, bool saved)
    {
        var toggle = new ToggleSwitch { IsOn = saved, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        AutomationProperties.SetName(toggle, Tr.T("Save for all devices") + ": " + label);
        toggle.Toggled += (_, _) => _ = Change(Model.SaveTunnels([id], toggle.IsOn));
        return Ui.Row(Ui.Label(label, null), toggle);
    }

    private Grid LackRow(string id, string name, List<(string Id, string Label)> tunnels)
    {
        var choose = new ComboBox { PlaceholderText = Tr.T("Choose a tunnel"), MinWidth = 180, IsEnabled = tunnels.Count > 0 };
        AutomationProperties.SetName(choose, name);
        foreach (var (_, label) in tunnels) choose.Items.Add(label);
        choose.SelectionChanged += (_, _) =>
        {
            if (choose.SelectedIndex >= 0) _ = Change(Model.UseTunnelFor(tunnels[choose.SelectedIndex].Id, id));
        };
        return Ui.Row(Ui.Label(name, null), choose);
    }

    private async Task LeaveTunnels()
    {
        var answer = await SyncDialogs.Choose(Root, Tr.T("Remove the saved tunnels for all devices too?"), Tr.T("Every device keeps the tunnels it has. Removing them ends this on your other devices as well."),
            () => Model.Sync is { Syncs: true, Tunnels.On: true }, (Tr.T("Remove for All"), "remove"), (Tr.T("Only Stop Here"), "stop"));
        // The switch goes back.
        if (answer is null) Rebuild();
        else await Change(Model.ShareTunnels(false, answer == "remove"));
    }
}
