using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Settings that are not one policy's: the defaults every policy and
/// folder falls back to, and what this computer does about encrypted
/// DNS whatever the policies say.
public sealed class SettingsPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Global, Model.Config.BlockDot, Model.Config.BlockDoh, Model.Config.DohCanary, Model.Config.OtherDns,
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Name }).ToList(),
    });

    protected override void Build(StackPanel page)
    {
        var save = Ui.Button("Save", null, () => { }, accent: true);
        page.Children.Add(Ui.Row(Ui.Title("Settings"), save));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A policy's own setting wins, then its folder's, then the defaults here."));
        var c = Model.Config;
        var g = c.Copy().Global ?? new Settings();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, g.Tunnels ?? [], "None ticked: each policy chooses its own tunnels.");
        var kill = new ToggleSwitch
        {
            Header = "Kill switch: when no tunnel works", IsOn = g.KillSwitch == true,
            OnContent = "Refuse the connections", OffContent = "Let them go out directly",
        };
        var (leak, readLeak) = Editors.LeakEditor(g.Leak, null, top: true);
        ComboBox Wide(string header, string? value)
        {
            var b = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
            b.Items.Add("Each policy's leak protection decides");
            b.Items.Add("Always refuse, for every program");
            b.Items.Add("Never refuse, whatever policies say");
            b.SelectedIndex = value switch { Words.Always => 1, Words.Never => 2, _ => 0 };
            return b;
        }
        string? Word(ComboBox b) => b.SelectedIndex switch { 1 => Words.Always, 2 => Words.Never, _ => null };
        var dot = Wide("DNS over TLS on this computer", c.BlockDot);
        var doh = Wide("Well-known DNS over HTTPS servers on this computer", c.BlockDoh);
        var canary = new ToggleSwitch
        {
            Header = "Ask browsers to turn their own encrypted DNS off", IsOn = c.DohCanary != false,
            OnContent = "On: the names Firefox and iCloud Private Relay check are answered \"no such name\"", OffContent = "Off",
        };
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading("Tunnels for policies that choose none"), tunnels, kill)));
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading("Leak protection"), leak)));
        var otherDns = new ComboBox { Header = "Other lookups go", HorizontalAlignment = HorizontalAlignment.Stretch };
        otherDns.Items.Add("Directly");
        foreach (var t in c.Tunnels) otherDns.Items.Add("Through " + t.Name);
        otherDns.SelectedIndex = Math.Max(0, c.Tunnels.FindIndex(t => t.Id == c.OtherDns) + 1);
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading("DNS lookups"), otherDns,
            Ui.Note("Away from saved routers, for name lookups no policy takes. If that tunnel can't answer, they go out directly."))));
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading("Encrypted DNS on this computer"), dot, doh, canary)));
        save.Click += async (_, _) =>
        {
            var (l, problem) = readLeak();
            if (problem is null)
            {
                g.Tunnels = readTunnels();
                g.KillSwitch = kill.IsOn ? true : null;
                g.Leak = l;
                g.Tidy();
                problem = await Model.Save(cfg =>
                {
                    cfg.Global = g.SaysNothing ? null : g;
                    cfg.BlockDot = Word(dot);
                    cfg.BlockDoh = Word(doh);
                    cfg.DohCanary = canary.IsOn ? null : false;
                    cfg.OtherDns = otherDns.SelectedIndex > 0 ? c.Tunnels[otherDns.SelectedIndex - 1].Id : null;
                });
            }
            if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
            else Rebuild();
        };
    }
}
