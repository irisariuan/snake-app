using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// What is up to this computer while it syncs (SnakeKit/SyncKept.cs).
public sealed partial class SyncPage
{
    private void ThisDevice(StackPanel page, SyncView v)
    {
        page.Children.Add(Ui.Heading(Tr.T("This device")));
        page.Children.Add(Ui.Card(
            Switched(Tr.T("Sync which policies are on"), Tr.T("When this is off, this device has its own switches for policies and folders, also in profiles. A policy that is new from another device is switched off here, and one that you make here is switched off on your other devices."),
                !v.OwnSwitches, on => _ = Switches(on)),
            Switched(Tr.T("Sync the settings for encrypted DNS"), Tr.T("Those for the whole device. Off: this device has its own."),
                !v.OwnDns, on => _ = Dns(on))));
        page.Children.Add(OnlyHere());
    }

    private static Grid Switched(string title, string detail, bool on, Action<bool> set)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        AutomationProperties.SetName(toggle, title);
        toggle.Toggled += (_, _) => set(toggle.IsOn);
        return Ui.Row(Ui.Label(title, detail), toggle);
    }

    /// The page is built again after a change: it stays open.
    private bool showsKept;

    private Expander OnlyHere()
    {
        var kept = new Expander
        {
            Header = Ui.Label(Tr.T("Only on this device"), Tr.T("Choose what your other devices do not get")), IsExpanded = showsKept,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = Items(),
        };
        kept.Expanding += (_, _) => showsKept = true;
        kept.Collapsed += (_, _) => showsKept = false;
        return kept;
    }

    private StackPanel Items()
    {
        var all = new StackPanel { Spacing = 12 };
        if (Model.Kept is not { } kept)
        {
            all.Children.Add(Model.KeptProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, Tr.T("Not available"), why) : Ui.Note(Tr.T("Asking the helper…")));
            return all;
        }
        all.Children.Add(Ui.Note(Tr.T("What you switch on stays on this device: your other devices do not see it, or go on with a version of their own. A folder counts with all that is in it.")));
        all.Children.Add(Ui.Note(Tr.T("A new policy goes to your other devices within seconds. To keep it here from the start, make it in a folder that is only on this device.")));
        if (kept.Waits.Count > 0) all.Children.Add(Ui.Heading(Tr.T("Changes that stay here for now")));
        foreach (var p in kept.Waits)
            foreach (var why in p.Why)
                all.Children.Add(Ui.Info(InfoBarSeverity.Warning, p.Name.ControlsShown(), why.Text, why.Uses is not { } used ? null
                    : Ui.Button(Tr.F($"Sync \u201c{why.Name.ControlsShown()}\u201d Too"), null, () => _ = KeepHere(new() { Kind = used.Kind, Id = used.Id, Name = why.Name }, false))));
        foreach (var (kind, title) in new[]
        {
            ("folder", Tr.T("Folders")), ("policy", Tr.T("Policies")), ("profile", Tr.T("Profiles")), ("exit", Tr.T("Exits")),
            ("list", Tr.T("Rule lists")), ("mitm_list", Tr.T("MITM rule lists")), ("extension", Tr.T("Extensions")),
        })
        {
            var these = kept.Items.FindAll(i => i.Kind == kind);
            if (these.Count == 0) continue;
            all.Children.Add(Ui.Heading(title));
            all.Children.Add(Ui.Card([.. these.Select(Item)]));
        }
        return all;
    }

    private Grid Item(SyncItem item)
    {
        var toggle = new ToggleSwitch { IsOn = item.Stays, OnContent = Tr.T("On"), OffContent = Tr.T("Off"), IsEnabled = item.Folder.Length == 0 || item.Taking };
        AutomationProperties.SetName(toggle, Tr.T("Only on this device") + ": " + item.Shown);
        toggle.Toggled += (_, _) => _ = KeepHere(item, toggle.IsOn);
        return Ui.Row(Ui.Label(item.Shown, item.Text), toggle);
    }

    // Each choice shows at once. When the helper asks first, the switch goes
    // back until the person has said more.

    private async Task Switches(bool sync, List<SwitchChange>? agreed = null)
    {
        if (await Asked(Model.OwnSwitches(!sync, agreed)) is not { } said) return;
        var changes = said.Asks!.Changes;
        if (await SyncDialogs.Choose(Root, Tr.T("Switch these as on your other devices?"), string.Join("\n", changes.Select(c => c.Text)), said.Still, (Tr.T("Switch Them"), "yes")) is null) return;
        await Switches(sync, changes);
    }

    private async Task Dns(bool sync, string which = "")
    {
        if (await Asked(Model.OwnDns(!sync, which)) is not { } said) return;
        if (await SyncDialogs.Choose(Root, Tr.T("Which settings for encrypted DNS should all devices have?"), Tr.T("They are not the same here and on your other devices."), said.Still,
                (Tr.T("Use This Device\u2019s Everywhere"), SyncAsk.Here), (Tr.T("Use Those of the Others"), SyncAsk.There)) is not { } answer) return;
        await Dns(sync, answer);
    }

    private async Task KeepHere(SyncItem item, bool here, string answer = "")
    {
        if (await Asked(Model.KeepHere(item, here, answer)) is not { Asks.Item: { } ask } said) return;
        if (await SyncDialogs.AskAbout(Root, item, ask, said.Still) is { } more) await KeepHere(item, here, more);
    }

    /// Waits for a choice; null: it was made, or could not be (told here).
    private async Task<AppModel.Choice?> Asked(Task<AppModel.Choice> choice)
    {
        var said = await choice;
        if (said is { Problem: null, Asks: null }) return null;
        // What is on screen went back, also when the page looks the same as before.
        Rebuild();
        if (said.Problem is null) return said;
        await Ui.Tell(Root, Tr.T("That did not work"), said.Problem);
        return null;
    }

    private async Task ShowKept()
    {
        showsKept = true;
        await Model.RefreshKept();
        Rebuild();
    }

    private async Task OffAndOn()
    {
        await Switches(false);
        await Switches(true);
    }
}
