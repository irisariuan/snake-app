using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace SnakeKit;

/// Rules in version 2 of the rule language, Hiss (github.com/irisariuan/snake-hiss).
/// Rules whose first line is "@rules 2" are in it, all others in version 1: no
/// setting says so. Their lines stand in Domains just as they are written.
///
/// The app does not read the language: colours, mistakes and conversion are the
/// helper's. What is here only counts lines and finds the plainest ones ("example.com"
/// by itself). It takes nothing it does not understand for such a line.
public static partial class Hiss
{
    public const string Header = "@rules 2";
    /// The helper runs it, and lets it stand in the MITM tab too.
    public const string Feature = "hiss", InMitm = "hiss_mitm";
    public const string Guide = "https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md";

    /// As config.IsHiss in snake-core: also a version that nobody knows yet, which the helper then refuses.
    public static bool Is(IEnumerable<string> lines) => lines.Select(Bare).FirstOrDefault(l => l.Length > 0) is { } first && IsHeader(first);

    public static bool Is(string text) => Is(text.Split('\n'));

    public static bool InHiss(this Policy p) => Is(p.Domains);

    public static bool InHiss(this RuleList l) => Is(l.Domains);

    /// The policy is in version 2: its rules and its MITM tab always are together,
    /// and either can be empty.
    public static bool IsInHiss(this Policy p) => p.InHiss() || Is(p.Mitm);

    /// Rules that say nothing go away, where the MITM tab says the version or has
    /// something: with a line in it a policy does not count as one that names no traffic.
    public static void SettleVersion(this Policy p)
    {
        if (p.InHiss() && p.Lists.Count == 0 && p.Mitm.Count + p.Content.Count > 0 && OnlyHeader(p.Domains)) p.Domains = [];
    }

    /// Nothing but the line that says the version, and no comment.
    public static bool OnlyHeader(IEnumerable<string> lines) => lines.Select(Bare).Where(l => l.Length > 0).ToList() is [var only] && IsHeader(only);

    private static string Bare(string line) => line.TrimStart('\uFEFF').Trim();

    private static bool IsHeader(string line) => line.StartsWith("@rules", StringComparison.Ordinal);

    /// The lines of an editor's text, each as it is.
    public static List<string> Lines(string text) => [.. text.Split('\n').Select(l => l.TrimEnd('\r'))];

    /// Two texts that an editor's box shows alike: it does not keep the last line's end.
    public static bool Same(string a, string b) => Boxed(a) == Boxed(b);

    /// A text as an editor's box gives it back.
    public static string Boxed(string text)
    {
        text = text.Replace("\r\n", "\n");
        return text.EndsWith('\n') ? text[..^1] : text;
    }

    /// Without the line that says the version.
    public static string WithoutHeader(string text)
    {
        var lines = Lines(text);
        var at = lines.FindIndex(l => Bare(l).Length > 0);
        if (at >= 0 && IsHeader(Bare(lines[at]))) lines.RemoveAt(at);
        return string.Join("\n", lines).Trim('\n');
    }

    /// Where the second of two first lines with the same version begins; 0: there is one at most.
    public static int SecondHeader(string text)
    {
        var (at, first) = (0, "");
        foreach (var line in text.Split('\n'))
        {
            var bare = Bare(line);
            if (bare.Length > 0)
            {
                if (first.Length > 0) return bare == first ? at : 0;
                if (!IsHeader(bare)) return 0;
                first = bare;
            }
            at += line.Length + 1;
        }
        return 0;
    }

    /// The lines that say something: not empty, no comment, not the version.
    private static IEnumerable<string> Said(IEnumerable<string> lines) =>
        lines.Select(Bare).Where(l => l.Length > 0 && l[0] != '#' && !IsHeader(l));

    /// How many lines say something.
    public static int Count(IEnumerable<string> lines) => Said(lines).Count();

    /// The site lines that rules have, in either version.
    public static int RuleCount(this Policy p) => (p.InHiss() ? Count(p.Domains) : p.Domains.Count) + p.Asns.Count + p.Cidrs.Count;

    /// The sites, addresses and networks that stand alone on a line, outside of
    /// any if: the policy routes them, whatever else its rules say. One too few is
    /// possible, one too many is not.
    public static List<string> Plain(IEnumerable<string> lines)
    {
        var said = Said(lines).Select(WithoutComment).ToList();
        var plain = new List<string>();
        var depth = 0;
        for (var i = 0; i < said.Count; i++)
        {
            if (depth == 0 && Target().IsMatch(said[i]) && (i == 0 || !GoesOn().IsMatch(said[i - 1])) && (i + 1 == said.Count || !Continues().IsMatch(said[i + 1])))
                plain.Add(said[i]);
            var signs = Quoted().Replace(said[i], "");
            depth = Math.Max(0, depth + signs.Count(c => c == '{') - signs.Count(c => c == '}'));
        }
        return plain;
    }

    /// What rules leave out, as "!example.com". A line that may do so in a way
    /// that is not read here is "!?".
    public static List<string> LeftOut(IEnumerable<string> lines) =>
        [.. Said(lines).Select(WithoutComment).Where(l => Not().IsMatch(l)).Select(l => l[0] == '!' && l.Count(c => c == '!') == 1 ? l : "!?")];

    /// The rules may be for some programs or devices only.
    public static bool NamesApps(IEnumerable<string> lines) => Said(lines).Any(l => App().IsMatch(l));

    private static string WithoutComment(string line) => Comment().Replace(line, "$1");

    /// A # in quotes begins none.
    [GeneratedRegex(@"^((?:'[^']*'|""(?:\\.|[^""\\])*""|[^'""])*?)\s+#.*$")]
    private static partial Regex Comment();

    /// example.com, 203.0.113.0/24, 2001:db8::/32 or AS13335.
    [GeneratedRegex(@"^(?:[\p{L}\p{M}\p{N}_-]*(?:\.[\p{L}\p{M}\p{N}_-]+)+(?:/\d+)?|[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*(?:/\d+)?|AS\d+)$")]
    private static partial Regex Target();

    /// The next line belongs to this one, and this one to the line before.
    [GeneratedRegex(@"(?:->|[,(|\[=]|(?<![\w.$-])(?:and|or|not|in|matches|contains))$")]
    private static partial Regex GoesOn();

    [GeneratedRegex(@"^(?:->|[,)|\]]|(?:and|or)(?![\w.-]))")]
    private static partial Regex Continues();

    [GeneratedRegex(@"'[^']*'|""(?:\\.|[^""\\])*""|/(?:\\.|[^/\\])+/")]
    private static partial Regex Quoted();

    /// A ! that is not the sign != between two values.
    [GeneratedRegex(@"^!|!(?!=\s)")]
    private static partial Regex Not();

    [GeneratedRegex(@"(?<![\w.$-])(?:app|device|group)\s*\(")]
    private static partial Regex App();

    /// Puts what an editor's boxes say into a policy: the Apps box, the Sites box
    /// (in either version) and the rule lists. What is wrong with the first bad
    /// line, and then nothing is changed.
    public static string? SetRules(this Policy p, string apps, string sites, IEnumerable<string> lists)
    {
        var hiss = Is(sites);
        if (Rule.Apply(p, [.. RulesText.Read(apps, hiss ? "" : sites), .. lists.Select(l => new Rule(RuleKind.List, l))]) is { } bad) return bad;
        if (hiss) p.Domains = Lines(sites);
        return null;
    }

    /// The first and last place in a text where the lines from one place to
    /// another begin.
    public static List<int> LineStarts(string text, int from, int to)
    {
        var starts = new List<int> { from == 0 ? 0 : text.LastIndexOf('\n', from - 1) + 1 };
        // A line that the stretch only touches with its end does not count.
        for (var i = text.IndexOf('\n', starts[0]); i >= 0 && i + 1 < to; i = text.IndexOf('\n', i + 1)) starts.Add(i + 1);
        return starts;
    }

    /// The spaces that the line at a place starts with, up to there.
    public static string Indent(string text, int at)
    {
        var start = LineStarts(text, at, at)[0];
        var end = start;
        while (end < at && text[end] is ' ' or '\t') end++;
        return text[start..end];
    }

    /// The small check for when the helper cannot be asked: comments, and nothing about the rest.
    internal static RulesCheck Local(string text)
    {
        var check = new RulesCheck();
        foreach (var l in Lines(text))
        {
            var line = new RuleLine { Line = check.Lines.Count + 1, Kind = Bare(l) switch { "" => "blank", ['#', ..] => "comment", _ => "rule" } };
            if (line.Kind == "comment") line.Parts.Add(new RulePart { Start = 0, Len = l.Length, Kind = RulePart.Comment });
            check.Lines.Add(line);
        }
        return check;
    }
}

/// Rules of version 1 as version 2 would have them (POST /v1/rules/convert).
/// Nothing is saved: the person looks at it first.
public sealed class ConvertedRules
{
    public sealed class Note
    {
        /// The rule as it was; "": the note is about all of them.
        [JsonPropertyName("rule")] public string Rule { get; set; } = "";
        [JsonPropertyName("text")] public string Text { get; set; } = "";
        /// The rule has no form in version 2: it is only a comment.
        [JsonPropertyName("lost")] public bool Lost { get; set; }
    }

    /// The policy's apps: some move into the rules.
    [JsonPropertyName("apps")] public List<string> Apps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("notes")] public List<Note> Notes { get; set => field = value ?? []; } = [];
    [JsonPropertyName("lost")] public int Lost { get; set; }
}

/// What is to be converted: a policy's apps and the text of its rules.
public sealed record RulesToConvert(
    [property: JsonPropertyName("apps")] List<string> Apps,
    [property: JsonPropertyName("text")] string Text,
    [property: JsonPropertyName("all_traffic")] bool AllTraffic = false,
    [property: JsonPropertyName("lists")] bool Lists = false,
    [property: JsonPropertyName("mode")] string Mode = "");

public partial interface IHelperApi
{
    /// Rules in version 2 in the usual form; they say the same.
    Task<string> FormatRulesAsync(string text, CancellationToken ct = default);
    /// Rules of version 1 in version 2. Throws why they cannot be.
    Task<ConvertedRules> ConvertRulesAsync(RulesToConvert rules, CancellationToken ct = default);

    /// A line that the helper made for a MITM tab, which is in version 1, in
    /// version 2 with its first line; or why it has no form there.
    async Task<(string? Rule, string? Why)> InHissAsync(string line, CancellationToken ct = default)
    {
        var got = await ConvertRulesAsync(new([], line, Mode: RulesText.ModeIntercept), ct);
        return got.Lost == 0 ? (got.Text, null)
            : (null, Tr.F($"This rule has no form in version 2: {Tr.Said(got.Notes.Find(n => n.Lost)?.Text ?? "")}"));
    }
}

public sealed partial class HelperClient
{
    public async Task<string> FormatRulesAsync(string text, CancellationToken ct = default) =>
        (await Known(Call<RuleListText>(HttpMethod.Post, "/v1/rules/format", Json.Write(new { text }), 15, ct), OlderHiss)).Text;

    public Task<ConvertedRules> ConvertRulesAsync(RulesToConvert rules, CancellationToken ct = default) =>
        Known(Call<ConvertedRules>(HttpMethod.Post, "/v1/rules/convert", Json.Write(rules), 60, ct), OlderHiss);

    private static string OlderHiss => Tr.T("the running helper is older and does not know version 2 of the rules; update Snake there");
}
