using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// What the helper read from a rule list's file (POST /v1/lists/read, the
/// core's rules.ReadList: the common formats of block lists).
public sealed class RuleListImport
{
    /// A line that is no rule.
    public sealed class LeftOutLine
    {
        [JsonPropertyName("line")] public int Line { get; set; }
        [JsonPropertyName("error")] public string Error { get; set; } = "";
    }

    [JsonPropertyName("list")] public RuleList List { get; set => field = value ?? new(); } = new();
    /// How many of its rules have Snake open sites.
    [JsonPropertyName("mitm")] public int Mitm { get; set; }
    /// The first of the lines left out, and how many there are.
    [JsonPropertyName("left_out")] public List<LeftOutLine> LeftOut { get; set => field = value ?? []; } = [];
    [JsonPropertyName("left_out_count")] public int LeftOutCount { get; set; }

    /// What was left out, for the person: null when nothing was.
    [JsonIgnore]
    public string? Note
    {
        get
        {
            if (LeftOutCount <= 0) return null;
            var said = new List<string> { LeftOutCount == 1 ? Tr.T("1 line is no rule and was left out.") : Tr.F($"{LeftOutCount} lines are no rules and were left out.") };
            said.AddRange(LeftOut.Take(3).Select(l => Tr.F($"Line {l.Line}: {Tr.Said(l.Error)}")));
            var more = LeftOutCount - said.Count + 1;
            if (more > 0 && said.Count > 1) said.Add(Tr.F($"and {more} more"));
            return string.Join("\n", said);
        }
    }

    /// A new list from a file, or from an address (source).
    public RuleList ToList(string name, string? source = null)
    {
        if (List.Name.Length == 0) List.Name = name;
        // A file's own address counts only when a download may use it.
        List.Source = source ?? RuleListDownload.Address(List.Source)?.ToString();
        return List;
    }
}

/// The answer to POST /v1/lists/text: a list as the text of a .rules file.
internal sealed class RuleListText
{
    [JsonPropertyName("text")] public string Text { get; set; } = "";
}

/// What a download did to its list.
public enum RuleListRefresh
{
    Changed, Same,
    /// The list was changed or deleted meanwhile, so it was left alone.
    OtherList,
}

/// Rule lists: named sets of site rules that several policies can use,
/// kept in a list of their own, such as a block list from the web.
public static class RuleLists
{
    /// The longest list shown as text to edit, in lines.
    public const int EditMax = 2000;

    /// Its rules: comments do not count.
    public static int Count(this RuleList l) => (l.InHiss() ? Hiss.RulesIn(l.Domains) : l.Domains.Count(d => !d.StartsWith('#'))) + l.Asns.Count + l.Cidrs.Count;

    /// Those that say which connections a policy takes.
    private static int PolicyCount(this RuleList l) => l.InHiss() ? Hiss.PolicyCount(l.Domains) + l.Asns.Count + l.Cidrs.Count : l.Count();

    public static bool TooLongToEdit(this RuleList l) => l.Domains.Count + l.Asns.Count + l.Cidrs.Count > EditMax;

    /// The rules as the text of a rule editor (the Sites box).
    public static string Text(this RuleList l) => RulesText.Sites(new Policy { Domains = l.Domains, Asns = l.Asns, Cidrs = l.Cidrs });

    /// Takes the rules from an editor's text. Returns the first problem,
    /// and then changes nothing.
    public static string? SetText(this RuleList l, string text)
    {
        if (Hiss.Is(text))
        {
            (l.Domains, l.Asns, l.Cidrs) = (Hiss.Lines(text), [], []);
            return null;
        }
        List<string> domains = [];
        // Each once, in their order.
        OrderedDictionary<long, bool> asns = [];
        OrderedDictionary<string, bool> cidrs = [];
        var number = 0;
        foreach (var line in text.Split('\n'))
        {
            number++;
            var t = line.Trim();
            // Comments stay: a list from the web says in them who made it.
            if (t.StartsWith('#')) domains.Add(t);
            foreach (var r in RulesText.Read("", t))
            {
                string? wrong = null;
                switch (r.Kind)
                {
                    case RuleKind.Site: domains.Add(r.Value); break;
                    case RuleKind.Range when IPNetwork.TryParse(r.Value, out _) || IPAddress.TryParse(r.Value, out _): cidrs.TryAdd(r.Value, true); break;
                    case RuleKind.Range: wrong = Tr.T("an address or range, such as 203.0.113.0/24"); break;
                    case RuleKind.Asn:
                        var digits = r.Value.StartsWith("as", StringComparison.OrdinalIgnoreCase) ? r.Value[2..] : r.Value;
                        if (uint.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n > 0) asns.TryAdd(n, true);
                        else wrong = Tr.T("a network number, such as asn:13335");
                        break;
                    default: return Tr.F($"line {number}: apps go in the policy, not in a list");
                }
                if (wrong is not null) return Tr.F($"line {number}: {wrong}");
            }
        }
        (l.Domains, l.Asns, l.Cidrs) = (domains, [.. asns.Keys], [.. cidrs.Keys]);
        return null;
    }

    /// A name for its .rules file, without the ending.
    public static string FileName(this RuleList l)
    {
        var safe = string.Concat(l.Name.Select(c => c < ' ' || "/:\\\"<>|?*".Contains(c) ? '-' : c)).Trim(' ', '.');
        return safe.Length == 0 ? "Rules" : safe;
    }

    /// Where it came from, short: the site of its address.
    public static string? Site(this RuleList l) => RuleListDownload.Address(l.Source)?.Host;

    public static RuleList? FindList(this ClientConfig c, string name) => c.RuleLists.Find(l => l.Name == name);

    /// The policies that use a rule list.
    public static List<Policy> PoliciesWithList(this ClientConfig c, string list) => c.Policies.FindAll(p => p.Lists.Contains(list));

    /// Saves a list in the place of the one named old (null: as a new
    /// one); the policies follow a new name. Returns why it cannot be, and
    /// then changes nothing.
    public static string? SaveList(this ClientConfig c, RuleList list, string? old)
    {
        var name = list.Name.Trim();
        var source = list.Source?.Trim();
        if (name.Length == 0) return Tr.T("The list needs a name.");
        if (!string.IsNullOrEmpty(source) && RuleListDownload.Address(source) is null) return Tr.T("The web address must start with https://.");
        if (name != old && c.FindList(name) is not null) return Tr.F($"There is a rule list named \u201c{name}\u201d already.");
        var at = old is null ? -1 : c.RuleLists.FindIndex(l => l.Name == old);
        // A policy with apps and no sites takes everything of its apps.
        if (at >= 0 && list.PolicyCount() == 0 && c.RuleLists[at].PolicyCount() > 0 && c.PoliciesWithList(old!).FirstOrDefault() is { } p)
            return Tr.F($"The policy \u201c{p.Name}\u201d uses this list, so it needs a rule. Without one the policy could take everything of its apps.");
        (list.Name, list.Source) = (name, string.IsNullOrEmpty(source) ? null : source);
        if (at < 0)
        {
            c.RuleLists.Add(list);
            return null;
        }
        c.RuleLists[at] = list;
        if (old != name)
            foreach (var user in c.PoliciesWithList(old!)) user.Lists = user.Lists.ConvertAll(l => l == old ? name : l);
        return null;
    }

    /// Puts what was downloaded in the list was, as it was when the
    /// download began. It keeps its name and its address. problem: why it
    /// could not be (the list is then left alone).
    public static RuleListRefresh RefreshList(this ClientConfig c, RuleList was, RuleListImport got, out string? problem)
    {
        problem = null;
        // A router's list is changed there.
        if (c.FindList(was.Name) is not { From: null } now || Json.Write(now) != Json.Write(was)) return RuleListRefresh.OtherList;
        var list = new RuleList
        {
            Name = was.Name, Source = was.Source, Description = string.IsNullOrEmpty(got.List.Description) ? was.Description : got.List.Description,
            Domains = got.List.Domains, Asns = got.List.Asns, Cidrs = got.List.Cidrs, Extra = was.Extra,
        };
        // As text: a rule of several lines is one entry or several.
        if (list.Text() == was.Text() && (list.Description ?? "") == (was.Description ?? "")) return RuleListRefresh.Same;
        problem = c.SaveList(list, was.Name);
        return RuleListRefresh.Changed;
    }

    /// Takes a list away. One a policy uses stays (false): without its
    /// rules the policy would cover less than it says, or everything of
    /// its apps.
    public static bool RemoveList(this ClientConfig c, string name)
    {
        if (c.PoliciesWithList(name).Count > 0) return false;
        c.RuleLists.RemoveAll(l => l.Name == name);
        return true;
    }
}

/// Downloads a rule list. The app does, not the helper: so the download
/// follows the person's policies as any other connection does.
public static class RuleListDownload
{
    private const int Megabytes = 5, Redirects = 5;
    public const int MaxBytes = Megabytes << 20;

    /// The address, when it is one a list can come from.
    public static Uri? Address(string? text) =>
        Uri.TryCreate(text?.Trim(), UriKind.Absolute, out var url) && url.Scheme == Uri.UriSchemeHttps && url.Host.Length > 0 ? url : null;

    /// A name for the list of an address: its file's.
    public static string NameOf(Uri url)
    {
        var file = Path.GetFileNameWithoutExtension(Uri.UnescapeDataString(url.AbsolutePath.TrimEnd('/')));
        return file.Length == 0 ? url.Host : file;
    }

    /// The text of a file; throws why it is none.
    public static string Text(ReadOnlySpan<byte> data)
    {
        if (data.Length > MaxBytes) throw TooLong();
        // A file may begin with the mark of its encoding.
        if (data.StartsWith(Encoding.UTF8.Preamble)) data = data[Encoding.UTF8.Preamble.Length..];
        try { return new UTF8Encoding(false, throwOnInvalidBytes: true).GetString(data); }
        catch (DecoderFallbackException) { throw new IOException(Tr.T("the file is not a text file")); }
    }

    private static IOException TooLong() => new(Tr.F($"the file is larger than {Megabytes} MB"));

    /// The text of a file on this computer.
    public static async Task<string> FromFile(string path)
    {
        // Not read when it is too long.
        if (new FileInfo(path).Length > MaxBytes) throw TooLong();
        return Text(await File.ReadAllBytesAsync(path));
    }

    /// Where a redirect leads: only to another https address.
    public static Uri Redirect(Uri from, Uri? to) =>
        to is not null && Uri.TryCreate(from, to, out var next) && Address(next.ToString()) is { } url
            ? url : throw new IOException(Tr.T("the site sends the download on to an address that is not https"));

    /// Downloads the text. Nothing is kept, and no cookies are sent.
    public static async Task<string> From(Uri url)
    {
        // Each step is looked at here.
        using var http = new HttpClient(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, ConnectTimeout = TimeSpan.FromSeconds(30) }) { Timeout = Timeout.InfiniteTimeSpan };
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(120));
        try
        {
            for (var step = 0; step <= Redirects; step++)
            {
                using var answer = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, limit.Token);
                var code = (int)answer.StatusCode;
                if (code is >= 300 and < 400)
                {
                    url = Redirect(url, answer.Headers.Location);
                    continue;
                }
                if (code != 200) throw new IOException(Tr.F($"the site answered {code}"));
                using var body = await answer.Content.ReadAsStreamAsync(limit.Token);
                using var data = new MemoryStream();
                var part = new byte[1 << 16];
                while (data.Length <= MaxBytes && await body.ReadAsync(part, limit.Token) is var n and > 0) data.Write(part, 0, n);
                return Text(data.GetBuffer().AsSpan(0, (int)data.Length));
            }
        }
        catch (OperationCanceledException)
        {
            throw new IOException(Tr.T("the download took too long"));
        }
        throw new IOException(Tr.T("the site sends the download on too many times"));
    }
}
