using System.Globalization;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// The helper's answer to POST /v1/rules/check: the coloured parts of
/// every line, what is wrong with a line (the same checks as saving),
/// and suggestions at the cursor. Offsets are UTF-16, as C# counts.
public sealed partial class RulesCheck
{
    [JsonPropertyName("lines")] public List<RuleLine> Lines { get; set => field = value ?? []; } = [];
    [JsonPropertyName("errors")] public int Errors { get; set; }
    [JsonPropertyName("warnings")] public int Warnings { get; set; }
    /// In version 2.1: how many rules have Snake open sites.
    [JsonPropertyName("mitm")] public int Mitm { get; set; }
    [JsonPropertyName("completion")] public RuleCompletion? Completion { get; set; }
}

public sealed class RuleLine
{
    /// From 1.
    [JsonPropertyName("line")] public int Line { get; set; }
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("parts")] public List<RulePart> Parts { get; set => field = value ?? []; } = [];
    /// The line would be refused when the policy is saved.
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// The line works, but likely not as meant.
    [JsonPropertyName("warning")] public string? Warning { get; set; }
    /// The stretch of the line the error or warning is about.
    [JsonPropertyName("mark")] public RulePart? Mark { get; set; }
}

/// A stretch of a line: start and length within the line.
public sealed class RulePart
{
    public const string Comment = "comment", Keyword = "keyword", Negate = "negate", Operator = "operator", Wildcard = "wildcard",
        Regex = "regex", Number = "number", Path = "path", Name = "name", Domain = "domain";
    /// Only rules in version 2 (Hiss) have these.
    public const string Text = "text", Escape = "escape", Variable = "variable", Function = "function", Type = "type",
        Trigger = "trigger", Fact = "fact", Action = "action", Argument = "argument", Mistake = "mistake";

    [JsonPropertyName("start")] public int Start { get; set; }
    [JsonPropertyName("len")] public int Len { get; set; }
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
}

/// Items replace the text from Start to End (offsets into the whole text).
public sealed class RuleCompletion
{
    [JsonPropertyName("start")] public int Start { get; set; }
    [JsonPropertyName("end")] public int End { get; set; }
    [JsonPropertyName("items")] public List<RuleItem> Items { get; set => field = value ?? []; } = [];

    /// Where a rule can go on in the next line, Enter stays a new line until
    /// a word is started: after ( , ; but not among options in [ ].
    public static bool NewLineFits(string text, int cursor)
    {
        var line = text[..Math.Clamp(cursor, 0, text.Length)];
        line = line[(line.LastIndexOf('\n') + 1)..];
        return line.LastIndexOf('[') <= line.LastIndexOf(']') && (line.Length == 0 || "(,; \t".Contains(line[^1]));
    }

    /// The suggestion goes on from the word as it is typed by now.
    public static bool GoesOn(RuleItem item, string word) =>
        item.Text.Length > word.Length && item.Text.StartsWith(word, StringComparison.OrdinalIgnoreCase);
}

public sealed class RuleItem
{
    public const string Keyword = "keyword", Recent = "recent", Path = "path", Name = "name", Value = "value";
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("detail")] public string? Detail { get; set; }
    [JsonPropertyName("kind")] public string Kind { get; set; } = Keyword;
}

/// The text the rule editors show, and back. The Apps box has one
/// app: line per program (!app: for one the policy leaves out); the
/// Sites box has sites, asn:N networks and cidr: address ranges, as the
/// helper's rules check reads them. An app line may give the program a
/// name (app[tag=web;route=false]:C:\...) that site lines use, so the
/// policy takes only those sites of it (app[tag=web]:youtube.com); a site
/// line may also name its program itself (app:(name:curl):example.com).
public static class RulesText
{
    public const string ModeApps = "apps", ModeSites = "sites";
    /// The sites of HTTPS interception.
    public const string ModeIntercept = "intercept";

    public static string Apps(Policy p) =>
        string.Join("\n", p.Apps.Select(AppLine).Concat(p.ExcludeApps.Select(a => "!app:" + a)));

    public static string Sites(Policy p) =>
        string.Join("\n", p.Domains
            .Concat(p.Asns.Select(a => "asn:" + a.ToString(CultureInfo.InvariantCulture)))
            .Concat(p.Cidrs.Select(c => "cidr:" + c)));

    /// An app rule as a line: its options, if any, stand right after the word app.
    private static string AppLine(string rule) => OptionsEnd(rule) > 0 ? "app" + rule : "app:" + rule;

    /// The length of the options an app rule starts with ([tag=web]:), 0
    /// for none (as config.OptionsEnd in the core).
    public static int OptionsEnd(string rule)
    {
        if (!rule.StartsWith('[')) return 0;
        var i = rule.IndexOf(']');
        return i >= 0 && i + 1 < rule.Length && rule[i + 1] == ':' ? i + 2 : 0;
    }

    /// A line of the Sites box that is for one program: app[...]:SITE or
    /// app:(APP RULE):SITE (with a ! in front it is one too, a wrong one).
    private static bool IsAppSite(string t)
    {
        if (t.StartsWith('!')) t = t[1..];
        return t.StartsWith("app[", StringComparison.OrdinalIgnoreCase)
            || (t.StartsWith("app:", StringComparison.OrdinalIgnoreCase) && t[4..].TrimStart().StartsWith('('));
    }

    /// The rule of a line without its comment; null for a blank or comment line.
    private static string? Rule(string line, bool app)
    {
        var t = line.Trim();
        if (t.Length == 0 || t.StartsWith('#')) return null;
        // App rules may hold # (a file name), also in a site line for
        // one program; other sites end at " #".
        if (!app && !IsAppSite(t) && t.IndexOf(" #", StringComparison.Ordinal) is var i and > 0) t = t[..i].TrimEnd();
        return t;
    }

    /// The rule of a program's own line (app:, !app:, app[...]:), null for another line.
    private static Rule? AppRule(string t)
    {
        if (t.StartsWith("!app[", StringComparison.OrdinalIgnoreCase)) return new Rule(RuleKind.NotProgram, t[4..]);
        if (t.StartsWith("app[", StringComparison.OrdinalIgnoreCase)) return new Rule(RuleKind.Program, t[3..]);
        if (t.StartsWith("!app:", StringComparison.OrdinalIgnoreCase)) return new Rule(RuleKind.NotProgram, t[5..].Trim());
        if (t.StartsWith("app:", StringComparison.OrdinalIgnoreCase)) return new Rule(RuleKind.Program, t[4..].Trim());
        return null;
    }

    /// What the editor says in place of the Sites box and the rule lists
    /// while "Route all traffic" hides them; null when there are none.
    public static string? HiddenNote(string sites, int lists)
    {
        var n = Hiss.Is(sites) ? Hiss.PolicyCount(sites.Split('\n')) : Read("", sites).Count;
        List<string> parts = [];
        if (n > 0) parts.Add(n == 1 ? Tr.T("1 rule") : Tr.F($"{n} rules"));
        if (lists > 0) parts.Add(lists == 1 ? Tr.T("1 rule list") : Tr.F($"{lists} rule lists"));
        return parts.Count == 0 ? null
            : Hiss.IsNewer(sites) ? Tr.F($"While this is on, only the rules in \u201c@place mitm\u201d count. The others are saved but not used: {string.Join(" · ", parts)}. This includes those with drop, so the sites they block open again.")
            : Tr.F($"Your rules are saved but not used while this is on: {string.Join(" · ", parts)}. This includes drop: lines, so the sites they block open again. Turn this off to see and use them.");
    }

    /// Reads both boxes into rules. Lines the check calls errors are
    /// refused before this, so what is left is taken as it is.
    public static List<Rule> Read(string apps, string sites)
    {
        var rules = new List<Rule>();
        foreach (var line in apps.Split('\n'))
        {
            if (Rule(line, app: true) is { } t && AppRule(t) is { } r) rules.Add(r);
        }
        foreach (var line in sites.Split('\n'))
        {
            // A program's own line in the wrong box (the check warns about it).
            if (Rule(line, app: true) is { } own && !IsAppSite(own) && AppRule(own) is { } r)
            {
                rules.Add(r);
                continue;
            }
            if (Rule(line, app: false) is not { } t) continue;
            var lo = t.ToLowerInvariant();
            if (lo.StartsWith("asn:")) rules.Add(new Rule(RuleKind.Asn, t[4..].Trim()));
            else if (lo.StartsWith("cidr:")) rules.Add(new Rule(RuleKind.Range, t[5..].Trim()));
            else if (lo.StartsWith("ip:")) rules.Add(new Rule(RuleKind.Range, t[3..].Trim()));
            else if (System.Net.IPNetwork.TryParse(t, out _) || System.Net.IPAddress.TryParse(t, out _)) rules.Add(new Rule(RuleKind.Range, t));
            else rules.Add(new Rule(RuleKind.Site, t));
        }
        return rules;
    }

    /// "Line 3 (Apps): what is wrong" for the first error, null when none.
    public static string? FirstError(RulesCheck check, string box) =>
        check.Lines.FirstOrDefault(l => !string.IsNullOrEmpty(l.Error)) is { } bad ? Tr.F($"Line {bad.Line} ({box}): {Format.Sentence(bad.Error!)}.") : null;

    private static readonly RuleItem[] StartApps =
    [
        new() { Text = "app:", Detail = Tr.T("a program the policy covers") },
        new() { Text = "!app:", Detail = Tr.T("a program it leaves out") },
    ];

    private static readonly RuleItem[] AppKinds =
    [
        new() { Text = "folder:", Detail = Tr.T("every program in a folder and below") },
        new() { Text = "exact:", Detail = Tr.T("one file, nothing else") },
        new() { Text = "where:", Detail = Tr.T("a pattern over the whole path") },
        new() { Text = "name:", Detail = Tr.T("a file name anywhere") },
        new() { Text = "pid:", Detail = Tr.T("one running process") },
        new() { Text = "children:", Detail = Tr.T("also the programs it starts") },
        new() { Text = "children[depth=", Detail = Tr.T("the programs it starts, down to a number of steps") },
    ];

    private static readonly RuleItem[] StartSites =
    [
        new() { Text = "asn:", Detail = Tr.T("a network number") },
        new() { Text = "cidr:", Detail = Tr.T("an address range") },
        new() { Text = "*.", Detail = Tr.T("every name under a site") },
    ];

    private static readonly RuleItem[] StartIntercept =
    [
        new() { Text = "drop:", Detail = Tr.T("block every request to a site, or what contains a text") },
        new() { Text = "record:", Detail = Tr.T("mark a site's requests in the live traffic") },
        new() { Text = "replace:", Detail = Tr.T("put another text in place of one") },
        new() { Text = "remove:", Detail = Tr.T("take a text out") },
        new() { Text = "append:", Detail = Tr.T("add a text at the end of what a site sends") },
        new() { Text = "header:", Detail = Tr.T("set, add or delete a header") },
        new() { Text = "slow:", Detail = Tr.T("delay a site or slow it down") },
        new() { Text = "fake:", Detail = Tr.T("answer a site's requests yourself") },
        new() { Text = "rewrite:", Detail = Tr.T("ask the site for another path, or another site") },
    ];

    /// A small check for when the helper cannot be asked (sample data,
    /// or a helper from before the rules check): colours, the plain
    /// errors, and rule words. The helper's own check knows more.
    public static RulesCheck Local(string text, string mode, int? cursor)
    {
        if (mode != ModeApps && Hiss.Is(text)) return Hiss.Local(text);
        var res = new RulesCheck();
        var lines = text.Split('\n');
        var seen = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < lines.Length; i++)
        {
            var l = lines[i].TrimEnd('\r');
            var ln = new RuleLine { Line = i + 1 };
            var lead = l.Length - l.TrimStart().Length;
            var t = l.Trim();
            var lo = t.ToLowerInvariant();
            void Part(int from, int to, string kind) { if (to > from) ln.Parts.Add(new RulePart { Start = from, Len = to - from, Kind = kind }); }
            if (t.Length == 0) ln.Kind = "blank";
            else if (t.StartsWith('#')) { ln.Kind = "comment"; Part(lead, l.Length, RulePart.Comment); }
            else if (mode != ModeIntercept && mode != ModeApps && IsAppSite(t))
            {
                ln.Kind = "site";
                var at = lead;
                if (t[0] == '!') { Part(at, at + 1, RulePart.Negate); at++; ln.Error = Tr.T("put the ! before the site, such as app[tag=web]:!example.com"); }
                Part(at, at + 3, RulePart.Keyword);
                Part(at + 3, l.Length, RulePart.Domain);
                if (l[at + 3] == '[' && OptionsEnd(l[(at + 3)..]) == 0) ln.Error ??= Tr.T("end the tag with ]: as in app[tag=web]:example.com");
            }
            else if (mode != ModeIntercept && (lo.StartsWith("app:") || lo.StartsWith("!app:") || lo.StartsWith("app[") || lo.StartsWith("!app[")))
            {
                var at = lead;
                ln.Kind = "app";
                if (t[0] == '!') { ln.Kind = "leftout"; Part(at, at + 1, RulePart.Negate); at++; }
                if (l[at + 3] == '[')
                {
                    var n = OptionsEnd(l[(at + 3)..]);
                    if (ln.Kind == "leftout") ln.Error = Tr.T("a program the policy leaves out takes no options");
                    else if (n == 0) ln.Error = Tr.T("end the options with ]: as in app[tag=web]:");
                    if (n == 0) n = 1;
                    Part(at, at + 3, RulePart.Keyword);
                    Part(at + 3, at + 3 + n, RulePart.Name);
                    at += 3 + n;
                }
                else
                {
                    Part(at, at + 4, RulePart.Keyword);
                    at += 4;
                }
                var after = l[at..].TrimStart();
                if (AppRules.ChildrenEnd(after) is var children and > 0) { at = l.Length - after.Length; Part(at, at + children, RulePart.Keyword); at += children; }
                var val = l[at..].Trim();
                var colon = val.IndexOf(':');
                var kindWord = colon > 1 ? val[..(colon + 1)].ToLowerInvariant() : "";
                if (AppKinds.Any(k => k.Text == kindWord) || kindWord is "id:" or "path:")
                {
                    var k0 = l.IndexOf(val, at, StringComparison.Ordinal);
                    Part(k0, k0 + kindWord.Length, RulePart.Keyword);
                    Part(k0 + kindWord.Length, l.Length, kindWord is "name:" or "id:" ? RulePart.Name : kindWord == "pid:" ? RulePart.Number : RulePart.Path);
                    if (kindWord == "pid:" && !int.TryParse(val[4..], out _)) ln.Error = Tr.T("a process id is a number, such as pid:1234");
                }
                else Part(l.IndexOf(val, at, StringComparison.Ordinal) is var s and >= 0 ? s : at, l.Length, RulePart.Path);
                if (val.Length == 0) ln.Error = Tr.F($"write a program after {l[lead..at].Trim()}, such as {l[lead..at].Trim()}C:\\Program Files\\App\\app.exe");
                if (mode == ModeSites && ln.Error is null) ln.Warning = Tr.T("app lines go in the Apps box");
            }
            else if (lo.StartsWith("asn:"))
            {
                ln.Kind = "asn";
                Part(lead, lead + 4, RulePart.Keyword);
                Part(lead + 4, l.Length, RulePart.Number);
                var n = t[4..].Trim().ToUpperInvariant();
                if (n.StartsWith("AS")) n = n[2..];
                if (!uint.TryParse(n, NumberStyles.None, CultureInfo.InvariantCulture, out var v) || v == 0) ln.Error = Tr.T("a network number, such as asn:13335");
            }
            else if (lo.StartsWith("cidr:") || lo.StartsWith("ip:"))
            {
                ln.Kind = "address";
                var k = t.IndexOf(':') + 1;
                Part(lead, lead + k, RulePart.Keyword);
                Part(lead + k, l.Length, RulePart.Number);
                var r = t[k..].Trim();
                if (!System.Net.IPNetwork.TryParse(r, out _) && !System.Net.IPAddress.TryParse(r, out _)) ln.Error = Tr.F($"an address or range, such as {t[..k]}203.0.113.0/24");
            }
            else if (System.Net.IPNetwork.TryParse(t, out _) || System.Net.IPAddress.TryParse(t, out _)) { ln.Kind = "address"; Part(lead, l.Length, RulePart.Number); }
            else
            {
                ln.Kind = "site";
                var at = lead;
                if (t.StartsWith('!')) { Part(at, at + 1, RulePart.Negate); at++; }
                for (var j = at; j < l.Length; j++)
                    if (l[j] is '*' or '?') Part(j, j + 1, RulePart.Wildcard);
                    else Part(j, j + 1, RulePart.Domain);
                // What stands behind a ; is a text there, with spaces.
                if (t.Contains(' ') && !t.Contains(" #") && !(mode == ModeIntercept && t.Contains(';'))) ln.Error = Tr.T("a site has no spaces");
            }
            if (ln.Kind is not ("blank" or "comment"))
            {
                if (mode == ModeApps && ln.Kind is not ("app" or "leftout"))
                    ln.Error = Tr.T("start an app line with app: (or !app: to leave the app out); sites go in the Sites box");
                if (seen.TryGetValue(t, out var j) && ln.Warning is null) ln.Warning = Tr.F($"the same rule as line {j + 1}");
                else seen.TryAdd(t, i);
                if (ln.Error is not null || ln.Warning is not null) ln.Mark = new RulePart { Start = lead, Len = t.Length };
            }
            if (ln.Error is not null) { ln.Warning = null; res.Errors++; }
            else if (ln.Warning is not null) res.Warnings++;
            res.Lines.Add(ln);
        }
        if (cursor is { } cur) res.Completion = LocalComplete(text, mode, Math.Clamp(cur, 0, text.Length));
        return res;
    }

    private static RuleCompletion? LocalComplete(string text, string mode, int cur)
    {
        var ls = text.LastIndexOf('\n', Math.Max(0, cur - 1)) + 1;
        if (cur == 0) ls = 0;
        var before = text[ls..cur];
        var lead = before.Length - before.TrimStart().Length;
        var typed = before[lead..];
        var lo = typed.ToLowerInvariant();
        if (lo.StartsWith('#')) return null;
        var c = new RuleCompletion { End = cur };
        void Add(IEnumerable<RuleItem> items, string t)
        {
            foreach (var it in items)
                if (it.Text.StartsWith(t, StringComparison.OrdinalIgnoreCase) && !it.Text.Equals(t, StringComparison.OrdinalIgnoreCase)) c.Items.Add(it);
        }
        if (mode == ModeIntercept)
        {
            c.Start = ls + lead;
            Add(StartIntercept, typed);
            return c;
        }
        if (lo.StartsWith("app:") || lo.StartsWith("!app:"))
        {
            var at = lo[0] == '!' ? 5 : 4;
            at += AppRules.ChildrenEnd(typed[at..]);
            if (lo[at..].Contains(':')) return null;
            c.Start = ls + lead + at;
            Add(AppKinds, typed[at..]);
            return c;
        }
        c.Start = ls + lead;
        Add(StartApps, typed);
        if (mode != ModeApps) Add(StartSites, typed);
        return c;
    }
}
