using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The newest connections and what was decided for each.
public sealed class ActivityPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, r = Model.Records.Select(r => (r.Time, r.Dst, r.Via, r.Error)).ToList() });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Activity"));
        if (HelperProblem(page)) return;
        if (Model.Records.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text("No connections yet."), Ui.Note("Every connection a program opens shows here with the policy that decided it.")));
            return;
        }
        page.Children.Add(Ui.Note("Newest first. Windows tries a refused connection three times, so a blocked one can show three times."));
        foreach (var r in Enumerable.Reverse(Model.Records).Take(200))
        {
            var (glyph, how) = r.Via switch
            {
                "block" => (Ui.Glyph.Blocked, "Blocked"),
                "direct" => (Ui.Glyph.Globe, "Direct"),
                var v when v.StartsWith("router:") => (Ui.Glyph.Network, "Router: " + v[7..]),
                var v => (Ui.Glyph.Vpn, "Tunnel " + v),
            };
            if (!string.IsNullOrEmpty(r.Error)) glyph = Ui.Glyph.Warning;
            var who = r.App.DisplayName.Length > 0 ? r.App.DisplayName : "Unknown program";
            if (r.App.StartedBy is { } parent) who += $" (started by {parent})";
            var where = string.IsNullOrEmpty(r.Name) ? r.Dst : $"{r.Name}  ({r.Dst})";
            var why = r.Verdict.Matched ? $"{how}, by policy \"{r.Verdict.PolicyName}\"" : $"{how}, no policy matched";
            var left = Ui.Across(12, Ui.Icon(glyph, 18), Ui.Stack(2, Ui.Text(who), Ui.Note(where), Ui.Note(why)));
            if (!string.IsNullOrEmpty(r.Error)) ((StackPanel)left.Children[1]).Children.Add(Ui.Note(r.Error));
            ToolTipService.SetToolTip(left, r.App.Path ?? "");
            var card = Ui.Card(Ui.Row(left, Ui.Note($"{r.Time.ToLocalTime():T}  {r.Network.ToUpperInvariant()}")));
            card.Padding = new Thickness(16, 10, 16, 10);
            page.Children.Add(card);
        }
    }
}
