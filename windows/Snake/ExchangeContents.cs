using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Snake;

/// The headers and bodies of a request and its answer, parsed or as they
/// came.
public sealed partial class ExchangeContents : StackPanel
{
    private const string RawKey = "live_traffic_raw";
    private Exchange exchange = new();
    private readonly AppModel? model;
    /// Only this, in place of an exchange.
    private readonly (string Title, ParsedExchange.Body Body)? message;
    private readonly StackPanel shown = Ui.Stack(8);

    /// chosen is called when the choice between parsed and raw changes.
    public ExchangeContents(Exchange e, AppModel model, Action? chosen = null)
    {
        (exchange, this.model) = (e, model);
        Spacing = 8;
        if (e.Parsed is not null)
        {
            var how = new SelectorBar();
            AutomationProperties.SetName(how, Tr.T("Show contents"));
            how.Items.Add(new SelectorBarItem { Text = Tr.T("Parsed") });
            how.Items.Add(new SelectorBarItem { Text = Tr.T("Raw") });
            how.SelectedItem = how.Items[Prefs.Get(RawKey, false) ? 1 : 0];
            how.SelectionChanged += (_, _) =>
            {
                Prefs.Set(RawKey, how.SelectedItem == how.Items[1]);
                Fill();
                chosen?.Invoke();
            };
            Children.Add(how);
        }
        Children.Add(shown);
        ActualThemeChanged += (_, _) => Fill();
        Fill();
    }

    /// A message of a WebSocket, shown as was chosen for all contents.
    public ExchangeContents(string title, ParsedExchange.Body body)
    {
        message = (title, body);
        Children.Add(shown);
        ActualThemeChanged += (_, _) => Fill();
        Fill();
    }

    /// Shows more of the same exchange, and keeps the choice above it with its
    /// focus. false: it has to be made anew.
    public bool Update(Exchange e)
    {
        if (e.Parsed is null != exchange.Parsed is null) return false;
        exchange = e;
        Fill();
        return true;
    }

    public void Fill()
    {
        shown.Children.Clear();
        if (message is { } m)
        {
            if (Prefs.Get(RawKey, false)) RawBody(m.Title, m.Body, null, true);
            else Parsed(m.Title, m.Body, null, true);
            return;
        }
        if (exchange.Parsed?.Changes is { Count: > 0 } changes) shown.Children.Add(RuleViews.Changes(changes));
        var (sent, answered) = (Lines(exchange.RequestHeaders), Lines(exchange.AnswerHeaders));
        if (exchange.Parsed is not { } p)
        {
            // The list has no contents, and an older helper does not parse.
            Raw(Tr.T("Request headers"), sent);
            Raw(Tr.T("Request body"), [exchange.RequestBody ?? ""]);
            Raw(Tr.T("Answer headers"), answered);
            Raw(Tr.T("Answer body"), [exchange.AnswerBody ?? ""]);
        }
        else if (Prefs.Get(RawKey, false))
        {
            Raw(Tr.T("Request headers"), sent);
            RawBody(Tr.T("Request body"), p.RequestBody, exchange.WholeRequest, true);
            Raw(Tr.T("Answer headers"), answered);
            RawBody(Tr.T("Answer body"), p.AnswerBody, exchange.WholeAnswer, false);
        }
        else
        {
            Fields(Tr.T("Parameters in the address"), p.Query);
            Fields(Tr.T("Request headers"), p.RequestHeaders);
            Parsed(Tr.T("Request body"), p.RequestBody, exchange.WholeRequest, true);
            Fields(Tr.T("Answer headers"), p.AnswerHeaders);
            Parsed(Tr.T("Answer body"), p.AnswerBody, exchange.WholeAnswer, false);
        }
    }

    private static List<string> Lines(List<string> headers) => [string.Join("\n", headers.Select(h => h.ControlsShown()))];

    private void Raw(string title, List<string> blocks)
    {
        if (blocks.All(b => b.Length == 0)) return;
        shown.Children.Add(Ui.Heading(title));
        shown.Children.Add(Blocks(blocks.Select(b => Code(ParsedExchange.WithoutLastBreak(b)))));
    }

    private void RawBody(string title, ParsedExchange.Body? body, Exchange.Whole? whole, bool sent)
    {
        if (body is null) return;
        if (body.Raw.Count == 0) shown.Children.Add(Ui.Heading(title));
        else Raw(title, body.Raw);
        Copy(string.Concat(body.Raw));
        Note(body, whole);
        Save(whole, sent);
    }

    /// All of a body: a selection ends with its block.
    private void Copy(string text)
    {
        if (text.Length > 0) shown.Children.Add(Ui.Button(Tr.T("Copy"), null, () => Ui.CopyPrivately(text)));
    }

    /// Saves a whole body where the person chooses.
    private void Save(Exchange.Whole? whole, bool sent)
    {
        if (whole is null || model is null) return;
        var problem = Ui.Note("");
        problem.Visibility = Visibility.Collapsed;
        var save = new Button { Content = Tr.T("Save body…") };
        save.Click += async (_, _) =>
        {
            save.IsEnabled = false;
            problem.Visibility = Visibility.Collapsed;
            try
            {
                var name = exchange.FileName(sent);
                var picker = new FileSavePicker(XamlRoot.ContentIslandEnvironment.AppWindowId) { SuggestedFileName = name, DefaultFileExtension = System.IO.Path.GetExtension(name) };
                picker.FileTypeChoices.Add(Tr.T("File"), new List<string> { System.IO.Path.GetExtension(name) });
                if (await picker.PickSaveFileAsync() is { } picked)
                {
                    // Beside it first: half a body never takes the place of a file.
                    var part = picked.Path + "." + Guid.NewGuid().ToString("N")[..8] + ".part";
                    try
                    {
                        await using (var to = File.Create(part)) await model.Helper.SaveBodyAsync(exchange.Id, sent, to);
                        File.Move(part, picked.Path, true);
                    }
                    finally
                    {
                        File.Delete(part); // there only if it failed
                    }
                }
            }
            catch (Exception x)
            {
                (problem.Text, problem.Visibility) = (model.Said(x), Visibility.Visible);
            }
            save.IsEnabled = true;
        };
        shown.Children.Add(Ui.Row(Ui.Note(Exchange.Size(whole.Size)), save));
        shown.Children.Add(problem);
    }

    /// What of a body is not there.
    private void Note(ParsedExchange.Body body, Exchange.Whole? whole)
    {
        if (whole is not null && body.Kind == ParsedExchange.Body.LeftOut)
            shown.Children.Add(Ui.Note(whole.Cut ? Tr.T("Only the start is kept, and it cannot be shown. Save it to open it with another app.") : Tr.T("This is not a text or picture that can be shown. Save it to open it with another app.")));
        else if (whole is { Cut: false } && body.Cut) shown.Children.Add(Ui.Note(Tr.T("Only the start is shown. Save it to see all of it.")));
        else if (body.Kind == ParsedExchange.Body.LeftOut) shown.Children.Add(Ui.Note(Tr.T("Not kept. Snake keeps only texts, Protobuf, and a few pictures that are not too large.")));
        else if (body.Cut) shown.Children.Add(Ui.Note(Tr.T("Only the start is kept.")));
    }

    private void Fields(string title, List<ParsedExchange.Field> list)
    {
        if (list.Count == 0) return;
        shown.Children.Add(Ui.Heading(title));
        Fields(list);
    }

    private void Fields(List<ParsedExchange.Field> list)
    {
        foreach (var f in list)
        {
            var lines = Ui.Stack(2, Ui.Note(f.Name));
            if (f.Parts.Count == 0) lines.Children.Add(Selectable(Ui.Text(f.Value ?? "")));
            foreach (var p in f.Parts)
            {
                var text = Selectable(Ui.Text(""));
                var quiet = !string.IsNullOrEmpty(p.Value);
                var name = new Run { Text = p.Name };
                if (quiet) name.Foreground = Ui.Brush("TextFillColorSecondaryBrush");
                text.Inlines.Add(name);
                if (quiet) text.Inlines.Add(new Run { Text = "  " + p.Value });
                lines.Children.Add(text);
            }
            shown.Children.Add(lines);
        }
    }

    private void Parsed(string title, ParsedExchange.Body? body, Exchange.Whole? whole, bool sent)
    {
        if (body is null) return;
        shown.Children.Add(Ui.Heading(string.IsNullOrEmpty(body.Format) ? title : title + " \u00b7 " + body.Format));
        switch (body.Kind)
        {
            case ParsedExchange.Body.Text:
                shown.Children.Add(Blocks(body.Blocks.Select(Coloured)));
                Copy(string.Concat(body.Blocks.SelectMany(b => b).Select(r => r.Text)));
                break;
            case ParsedExchange.Body.Form:
                Fields(body.Fields);
                break;
            case ParsedExchange.Body.Image:
                var place = Ui.Stack(4);
                shown.Children.Add(place);
                _ = Picture(place, body.Data);
                break;
            case ParsedExchange.Body.LeftOut:
                break;
            default:
                shown.Children.Add(Blocks(body.Raw.Select(b => Code(ParsedExchange.WithoutLastBreak(b)))));
                break;
        }
        Note(body, whole);
        Save(whole, sent);
    }

    private static StackPanel Blocks(IEnumerable<TextBlock> blocks) => Ui.Stack(0, [.. blocks]);

    private static TextBlock Selectable(TextBlock t)
    {
        t.IsTextSelectionEnabled = true;
        return t;
    }

    private static TextBlock Code(string text)
    {
        var t = Selectable(Ui.Text(text));
        (t.FontFamily, t.FontSize) = (new FontFamily("Cascadia Mono, Consolas"), 12);
        return t;
    }

    private TextBlock Coloured(List<ParsedExchange.Run> runs)
    {
        var t = Code("");
        for (var i = 0; i < runs.Count; i++)
        {
            var run = new Run { Text = i == runs.Count - 1 ? ParsedExchange.WithoutLastBreak(runs[i].Text) : runs[i].Text };
            if (runs[i].Colour(ActualTheme == ElementTheme.Dark) is { } c) run.Foreground = Brush(c);
            t.Inlines.Add(run);
        }
        return t;
    }

    private readonly Dictionary<uint, SolidColorBrush> brushes = [];

    private SolidColorBrush Brush(uint c) => brushes.TryGetValue(c, out var b) ? b : brushes[c] = new SolidColorBrush(Ui.Rgb(c));

    /// A small file can claim to be a huge picture, which takes that much
    /// memory to open.
    private const long MostPixels = 64_000_000;
    /// No larger than it is shown.
    private const int MostShown = 1200;

    /// A picture from a site. Nothing is loaded: it is what went through.
    private static async Task Picture(StackPanel place, byte[] data)
    {
        try
        {
            using var stream = new InMemoryRandomAccessStream();
            await stream.WriteAsync(data.AsBuffer());
            stream.Seek(0);
            var about = await BitmapDecoder.CreateAsync(stream);
            var (width, height) = (about.OrientedPixelWidth, about.OrientedPixelHeight);
            if (width == 0 || height == 0 || (long)width * height > MostPixels) throw new InvalidDataException();
            // Only the frame that was measured: a BitmapImage would open
            // the file by itself, animations and all.
            var part = Math.Min(1, MostShown / (double)Math.Max(width, height));
            uint Scaled(uint n) => (uint)Math.Max(1, Math.Round(n * part));
            var scale = new BitmapTransform { ScaledWidth = Scaled(about.PixelWidth), ScaledHeight = Scaled(about.PixelHeight), InterpolationMode = BitmapInterpolationMode.Fant };
            using var bitmap = await about.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, scale,
                ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
            var picture = new SoftwareBitmapSource();
            await picture.SetBitmapAsync(bitmap);
            var image = new Image { Source = picture, Stretch = Stretch.Uniform, MaxWidth = width, MaxHeight = Math.Min(height, 400), HorizontalAlignment = HorizontalAlignment.Left };
            AutomationProperties.SetName(image, Tr.T("Picture"));
            place.Children.Add(image);
            place.Children.Add(Ui.Note($"{width} \u00d7 {height} \u00b7 {Exchange.Size(data.Length)}"));
        }
        catch (Exception) // whatever the decoder thinks of it
        {
            place.Children.Clear();
            place.Children.Add(Ui.Note(Tr.T("This picture cannot be shown.")));
        }
    }
}
