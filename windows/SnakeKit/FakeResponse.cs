using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace SnakeKit;

/// A fake: line in parts (snake-hiss sitelist.Fake): Snake answers a request itself.
public sealed class FakeResponse
{
    public sealed class Header
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("value")] public string Value { get; set; } = "";
    }

    /// With a path, as in the line.
    [JsonPropertyName("site")] public string Site { get; set; } = "";
    [JsonPropertyName("methods")] public List<string> Methods { get; set => field = value ?? []; } = [];
    /// What a request must have in its address, as id=1 or only id, and its headers, as X-Test: 1.
    [JsonPropertyName("params")] public List<string> Params { get; set => field = value ?? []; } = [];
    [JsonPropertyName("req_headers")] public List<string> ReqHeaders { get; set => field = value ?? []; } = [];
    /// What a request must contain, in Part of it (null: anywhere).
    [JsonPropertyName("text")] public string? Text { get; set; }
    [JsonPropertyName("part")] public string? Part { get; set; }
    [JsonPropertyName("regex")] public bool? Regex { get; set; }
    [JsonPropertyName("apps")] public List<string> Apps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("status")] public int Status { get; set; } = 200;
    /// The Content-Type (null: the helper finds it out).
    [JsonPropertyName("type")] public string? Type { get; set; }
    [JsonPropertyName("headers")] public List<Header> Headers { get; set => field = value ?? []; } = [];
    /// Base64 with Binary.
    [JsonPropertyName("body")] public string? Body { get; set; }
    [JsonPropertyName("binary")] public bool? Binary { get; set; }
    [JsonPropertyName("vars")] public bool? Vars { get; set; }
    [JsonPropertyName("delay_ms")] public long? DelayMs { get; set; }
    /// What stands behind # in the line.
    [JsonPropertyName("comment")] public string? Comment { get; set; }

    [JsonIgnore] public string HeadersText => string.Join("\n", Headers.Select(h => $"{h.Name}: {h.Value}"));
    [JsonIgnore] public string DelayText => DelayMs is > 0 and var ms ? (ms / 1000m).ToString("0.###", CultureInfo.InvariantCulture) : "";
    [JsonIgnore] public string AppsText => RulesText.Apps(new Policy { Apps = Apps });

    /// The body for a text box, which has \r for a new line.
    [JsonIgnore] public string BodyText => Body?.Replace("\r\n", "\r").Replace('\n', '\r') ?? "";

    /// What the text box now has becomes the body; the new lines of one that
    /// nobody changed stay as they were.
    public void TakeBody(string typed)
    {
        typed = typed.Replace("\r\n", "\r").Replace('\n', '\r');
        if (typed != BodyText) Body = typed.Replace('\r', '\n');
    }

    /// Takes the texts of the form. Returns what is wrong with them.
    public string? Take(string status, string methods, string headers, string delay, string apps)
    {
        if (!int.TryParse(status.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var number) || number == 0) return Tr.T("Enter the status as a number, such as 404.");
        var lines = Interception.Lines(headers);
        if (lines.Exists(l => !l.Contains(':'))) return Tr.T("Write each header as Name: value, one per line.");
        var seconds = 0m;
        if (delay.Trim() is { Length: > 0 } d && (!decimal.TryParse(d.Replace(',', '.'), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out seconds) || seconds > 60))
            return Tr.T("Enter the delay in seconds, 60 at most.");
        var rules = RulesText.Read(apps, "");
        if (rules.Any(r => r.Kind == RuleKind.NotProgram)) return Tr.T("A content rule cannot leave an app out: list the apps it is for.");
        Site = Site.Trim();
        Status = number;
        Methods = [.. methods.Split([',', ' ', '\t'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Select(m => m.ToUpperInvariant())];
        Headers = [.. lines.Select(l => new Header { Name = l[..l.IndexOf(':')].Trim(), Value = l[(l.IndexOf(':') + 1)..].Trim() })];
        DelayMs = seconds == 0 ? null : (long)Math.Round(seconds * 1000);
        Apps = [.. rules.Select(r => r.Value).Distinct()];
        if (string.IsNullOrEmpty(Text)) (Text, Part, Regex) = (null, null, null);
        if (string.IsNullOrEmpty(Part)) Part = null;
        if (string.IsNullOrWhiteSpace(Type)) Type = null;
        if (string.IsNullOrEmpty(Body)) Body = null;
        if (Binary == true) Body = Body is null ? null : string.Concat(Body.Where(c => !char.IsWhiteSpace(c)));
        return null;
    }
}

/// What the helper says about a fake: line (daemon.FakeLine).
public sealed class FakeLine
{
    [JsonPropertyName("fake")] public FakeResponse? Fake { get; set; }
    [JsonPropertyName("line")] public string? Line { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
}

/// The fake: lines in the text of a policy's MITM tab.
public static partial class FakeLines
{
    /// At: its place among the lines.
    public sealed record Entry(int At, string Line);

    [GeneratedRegex(@"^fake\s*[\[:]", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex Start();

    public static List<Entry> All(string text) =>
        [.. text.Split('\n').Select((l, i) => new Entry(i, l.Trim())).Where(e => Start().IsMatch(e.Line))];

    /// The text with line in the place of old, or at its end when that is
    /// gone or null.
    public static string Putting(string line, Entry? old, string text)
    {
        var lines = text.Split('\n').ToList();
        var now = All(text);
        if (old is not null && (now.Find(e => e == old) ?? now.Find(e => e.Line == old.Line)) is { } there) lines[there.At] = line;
        else
        {
            while (lines.Count > 0 && string.IsNullOrWhiteSpace(lines[^1])) lines.RemoveAt(lines.Count - 1);
            lines.Add(line);
        }
        return string.Join("\n", lines);
    }
}
