using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The background service: its state, installing, updating, removing.
public sealed class HelperPage(AppModel model) : LivePage(model)
{
    private bool working;
    private string? result;

    protected override string Key() => Json.Write(new { Model.Problem, Model.HelperMissing, v = Model.Status?.Version, b = Model.Status?.Build, Model.UpdateNeeded, working, result });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Tr.T("Helper")));
        page.Children.Add(Ui.Note(Tr.T("Snake routes through a small Windows service, the helper. It runs as the system, starts with Windows, and only your account and administrators can control it. Installing it asks for an administrator once.")));
        if (Model.Demo)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Sample data"), "The app was started with SNAKE_DEMO=1 and is not talking to a helper."));
            return;
        }
        var running = Model.Status is not null;
        var state = running ? Tr.F($"Running, version {Model.Status!.Version}") : Model.HelperMissing ? Tr.T("Not running") : Tr.T("Not reachable");
        var card = Ui.Card(Ui.Lead(Ui.Icon(running ? Ui.Glyph.Completed : Ui.Glyph.Warning, 28), Ui.Stack(2, Ui.Big(state),
            Ui.Note(running ? Tr.F($"Service \"Snake Helper\", network adapter {Model.Status!.Interface}") : Model.Problem ?? ""))));
        page.Children.Add(card);

        if (!HelperInstall.HasBundledHelper)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("This copy of the app does not carry the helper"),
                Tr.T("Put snaked.exe and wintun.dll in the app's helper folder (scripts\\build.ps1 does that), or install the helper from a terminal: snaked.exe install")));
            return;
        }
        if (running && Model.UpdateNeeded)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("An update is ready"), Tr.T("The installed helper is not the one this version of the app carries.")));

        var install = Ui.Button(running ? (Model.UpdateNeeded ? Tr.T("Update helper…") : Tr.T("Install again…")) : Tr.T("Install helper…"), null, () => _ = Run(HelperInstall.Install, Tr.T("Installed.")),
            accent: !running || Model.UpdateNeeded);
        var remove = Ui.Button(Tr.T("Remove helper…"), null, () => _ = Remove());
        install.IsEnabled = remove.IsEnabled = !working;
        var buttons = Ui.Across(8, install);
        if (running) buttons.Children.Add(remove);
        if (working) buttons.Children.Add(new ProgressRing { IsActive = true, Width = 20, Height = 20 });
        page.Children.Add(buttons);
        if (result is not null) page.Children.Add(Ui.Note(result));
        page.Children.Add(Ui.Note(Tr.T("Removing the helper keeps your policies and tunnels (C:\\ProgramData\\Snake).")));
    }

    private async Task Remove()
    {
        if (!await Ui.Confirm(XamlRoot, Tr.T("Remove the helper?"), Tr.T("Snake stops routing until the helper is installed again. Your policies and tunnels are kept.") + (Model.Config.Mitm is null ? "" : "\n\n" + Tr.T("Before you remove it, stop trusting its certificate on the HTTPS interception page.")), Tr.T("Remove"))) return;
        await Run(HelperInstall.Uninstall, Tr.T("Removed."));
    }

    private async Task Run(Func<Task<string?>> action, string done)
    {
        working = true;
        result = null;
        Rebuild();
        var problem = await action();
        await Model.Refresh(withConfig: true);
        working = false;
        result = problem ?? done;
        Rebuild();
    }
}
