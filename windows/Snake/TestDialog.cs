using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Asks the helper which policy a connection would follow; none is made.
public static class TestDialog
{
    /// sample: a site asked about at once (for screenshots).
    public static async Task Show(AppModel model, XamlRoot root, string? sample = null)
    {
        TextBox Box(string header, string example) => new() { Header = header, PlaceholderText = example, IsSpellCheckEnabled = false };
        var app = Box("Program", @"C:\Program Files\App\app.exe");
        var site = Box("Site", "example.com");
        var address = Box("Address", "203.0.113.7");
        site.Text = sample ?? "";
        var result = new InfoBar { IsClosable = false, IsOpen = false };
        var dialog = Editors.Dialog(root, "Test a connection", Ui.Stack(12,
            Ui.Note("See which policy a connection would follow. Fill in what you know: one is enough."), app, site, address, result), 480);
        dialog.PrimaryButtonText = "Test";
        dialog.CloseButtonText = "Close";
        // An answer is about what was asked: another question drops it.
        var asked = 0;
        void Changed()
        {
            asked++;
            result.IsOpen = false;
            dialog.IsPrimaryButtonEnabled = new[] { app, site, address }.Any(b => b.Text.Trim().Length > 0);
        }
        foreach (var box in new[] { app, site, address }) box.TextChanged += (_, _) => Changed();
        Changed();
        async Task Ask()
        {
            var mine = ++asked;
            dialog.IsPrimaryButtonEnabled = false;
            var (severity, title, text) = (InfoBarSeverity.Informational, "Result", "");
            try
            {
                var v = await model.Helper.TestAsync(app.Text.Trim().Trim('"'), site.Text.Trim(), address.Text.Trim());
                text = v.Describe(model.Config);
            }
            catch (Exception e)
            {
                (severity, title, text) = (InfoBarSeverity.Error, "Could not test", e.Message);
            }
            if (mine != asked) return;
            (result.Severity, result.Title, result.Message, result.IsOpen) = (severity, title, text, true);
            dialog.IsPrimaryButtonEnabled = true;
        }
        // The button asks; only Close closes.
        dialog.PrimaryButtonClick += (sender, args) =>
        {
            args.Cancel = true;
            _ = Ask();
        };
        if (sample is not null) dialog.Opened += (_, _) => _ = Ask();
        await Ui.InTurn(dialog);
    }
}
