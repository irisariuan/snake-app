using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// HTTPS interception (config.MITM in snake-core): Snake answers the
/// connections to listed sites itself, with certificates of an authority
/// that only this computer has, and opens its own connections to the sites.
public sealed class Interception
{
    /// Null when off, as the helper leaves it out.
    [JsonPropertyName("on")] public bool? On { get; set; }
    /// Names; each covers its subdomains, "*" is every site, "!name" is
    /// left alone whatever else is listed.
    [JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    /// The whole list when it needs more than names: rules, as in a policy,
    /// and what is done with a site's traffic (shared/sitelist in the core).
    /// Null: the helper has none, or does not know the field.
    [JsonPropertyName("site_rules")] public List<string>? SiteRules { get; set; }
    /// Only sites whose name can be hidden (ECH).
    [JsonPropertyName("ech_only")] public bool? EchOnly { get; set; }
    /// Refuse the connections of programs that do not accept the
    /// certificate, instead of leaving them alone.
    [JsonPropertyName("block_refused")] public bool? BlockRefused { get; set; }
    [JsonPropertyName("rules")] public List<ContentRule> Rules { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsEmpty => On != true && EchOnly != true && BlockRefused != true && Domains.Count == 0 && SiteRules is null && Rules.Count == 0 && Extra is not { Count: > 0 };

    /// The list as the editor shows it, a rule per line.
    [JsonIgnore] public IEnumerable<string> Entries => Domains.Concat(SiteRules ?? []);

    /// A name as the helper keeps it there; an address is refused as a rule.
    private static readonly System.Text.RegularExpressions.Regex PlainName = new(@"^!?(?![0-9.]+$)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+\z");

    /// Takes the editor's text, as the helper saves it: it keeps a list of plain names in
    /// Domains, where older versions find it.
    public void SetList(string text)
    {
        var lines = Lines(text);
        var names = lines.ConvertAll(l => l.ToLowerInvariant());
        // SiteRules is sent also when it is empty: without the field the
        // helper keeps the list.
        var plain = names.TrueForAll(n => n == "*" || PlainName.IsMatch(n));
        Domains = plain ? names.Distinct().ToList() : [];
        SiteRules = plain ? [] : lines;
    }

    /// "3 sites", "4 rules", "Every site".
    [JsonIgnore]
    public string SitesText
    {
        get
        {
            var lines = Entries.Where(d => !d.StartsWith('#')).ToList();
            if (lines.Contains("*") || lines.Contains("**")) return Tr.T("Every site");
            if (SiteRules is { Count: > 0 }) return lines.Count == 1 ? Tr.T("1 rule") : Tr.F($"{lines.Count} rules");
            var n = lines.Count(d => !d.StartsWith('!'));
            return n == 1 ? Tr.T("1 site") : Tr.F($"{n} sites");
        }
    }

    /// The lines of a text box (WinUI ends them with \r) that hold something.
    internal static List<string> Lines(string text) =>
        text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();

    /// Where a rule is now (-1: gone).
    public int IndexOf(ContentRule rule)
    {
        var text = Json.Write(rule);
        return Rules.FindIndex(r => Json.Write(r) == text);
    }

    /// Puts a rule in the place of old, wherever that is now; at the end
    /// when there is no old one or it is gone.
    public void Save(ContentRule rule, ContentRule? old)
    {
        var i = old is null ? -1 : IndexOf(old);
        if (i < 0) Rules.Add(rule);
        else Rules[i] = rule;
    }

    public void Remove(ContentRule rule)
    {
        if (IndexOf(rule) is var i and >= 0) Rules.RemoveAt(i);
    }
}

public static class Intercepting
{
    /// Changes the interception settings; none are kept while they are empty.
    public static void Intercept(this ClientConfig config, Action<Interception> change)
    {
        var m = config.Mitm ?? new Interception();
        change(m);
        config.Mitm = m.IsEmpty ? null : m;
    }
}

/// A rule for what is inside intercepted connections (config.ContentRule).
public sealed class ContentRule
{
    public const string Upload = "upload", Download = "download";
    public const string Url = "url", Headers = "headers", Body = "body";
    public const string Record = "record", Block = "block", Replace = "replace";

    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("disabled")] public bool? Disabled { get; set; }
    /// As in Interception.Domains, each optionally with a path.
    [JsonPropertyName("sites")] public List<string> Sites { get; set => field = value ?? []; } = [];
    /// App rules, as in a policy (none: every program).
    [JsonPropertyName("apps")] public List<string> Apps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("direction")] public string Direction { get; set; } = Download;
    [JsonPropertyName("where")] public string Where { get; set; } = Body;
    [JsonPropertyName("pattern")] public string Pattern { get; set; } = "";
    [JsonPropertyName("regex")] public bool? Regex { get; set; }
    [JsonPropertyName("action")] public string Action { get; set; } = Record;
    [JsonPropertyName("replace")] public string? Replacement { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public string Title => string.IsNullOrEmpty(Name) ? Pattern : Name;

    /// "Block it · What the site answers · Body".
    [JsonIgnore] public string Detail => string.Join(" \u00b7 ", ActionText(Action), DirectionText(Direction), WhereText(Where));

    /// The apps as the editor shows them, one app: line each.
    [JsonIgnore] public string AppsText => RulesText.Apps(new Policy { Apps = Apps });

    public static readonly string[] Directions = [Upload, Download];
    public static readonly string[] Actions = [Record, Block, Replace];

    /// Where a message of a direction can be looked at: only a request has an address.
    public static string[] Places(string direction) => direction == Upload ? [Url, Headers, Body] : [Headers, Body];

    // What a newer helper may add shows as it is written.
    public static string DirectionText(string d) => d switch { Upload => Tr.T("What the app sends"), Download => Tr.T("What the site answers"), _ => d };

    public static string WhereText(string w) => w switch { Url => Tr.T("Address"), Headers => Tr.T("Headers"), Body => Tr.T("Body"), _ => w };

    public static string ActionText(string a) => a switch { Record or "" => Tr.T("Record it"), Block => Tr.T("Block it"), Replace => Tr.T("Replace it"), _ => a };

    /// Takes the editor's texts and drops what the other choices make
    /// meaningless. Returns what is wrong.
    public string? Take(string name, string sites, string apps)
    {
        if (Pattern.Length == 0) return Tr.T("Enter the text to look for.");
        var rules = RulesText.Read(apps, "");
        if (rules.Any(r => r.Kind == RuleKind.NotProgram)) return Tr.T("A content rule cannot leave an app out: list the apps it is for.");
        Name = name.Trim() is { Length: > 0 } n ? n : null;
        Sites = Interception.Lines(sites);
        Apps = rules.Select(r => r.Value).Distinct().ToList();
        if (Array.IndexOf(Places(Direction), Where) < 0) Where = Body;
        if (Action != Replace || Replacement is "") Replacement = null;
        if (Regex != true) Regex = null;
        return null;
    }
}

/// What the helper says about interception (GET /v1/mitm).
public sealed class InterceptionStatus
{
    public sealed class Info
    {
        [JsonPropertyName("subject")] public string Subject { get; set; } = "";
        [JsonPropertyName("fingerprint")] public string Fingerprint { get; set; } = "";
        [JsonPropertyName("not_after")] public DateTimeOffset NotAfter { get; set; }
    }

    /// A program's connections to a site that are left alone, or blocked.
    public sealed class LeftAlone
    {
        [JsonPropertyName("app")] public AppInfo App { get; set => field = value ?? new(); } = new();
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("reason")] public string Reason { get; set; } = "";
        [JsonPropertyName("blocked")] public bool? Blocked { get; set; }
    }

    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("ca")] public Info? Ca { get; set; }
    /// Why nothing is intercepted though it is on.
    [JsonPropertyName("problem")] public string? Problem { get; set; }
    [JsonPropertyName("list")] public List<LeftAlone> List { get; set => field = value ?? []; } = [];
}

/// The certificate authority, to be trusted by Windows.
public sealed class Authority
{
    [JsonPropertyName("info")] public InterceptionStatus.Info Info { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("der")] public byte[] Der { get; set; } = [];
    /// A certificate by the authority for a name no site has: whether
    /// Windows takes it says whether the authority is trusted.
    [JsonPropertyName("probe")] public byte[] Probe { get; set; } = [];

    /// Whether the system would take a certificate of this authority.
    public bool IsTrusted()
    {
        using var leaf = X509CertificateLoader.LoadCertificate(Probe);
        using var root = X509CertificateLoader.LoadCertificate(Der);
        using var chain = new X509Chain();
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.DisableCertificateDownloads = true;
        chain.ChainPolicy.ExtraStore.Add(root);
        return chain.Build(leaf);
    }

    /// Puts the authority on this user's list of trusted ones, or takes it
    /// off. Windows may ask the person first, so not for the UI thread.
    /// False: the person said no.
    public bool Trust(bool on)
    {
        using var root = X509CertificateLoader.LoadCertificate(Der);
        using var store = new X509Store(StoreName.Root, StoreLocation.CurrentUser);
        store.Open(OpenFlags.ReadWrite);
        try
        {
            if (on) store.Add(root);
            else store.Remove(root);
            return true;
        }
        catch (System.Security.Cryptography.CryptographicException e) when (e.HResult == Cancelled) { return false; }
    }

    /// ERROR_CANCELLED (1223) as an HRESULT.
    private const int Cancelled = unchecked((int)0x800704C7);
}

/// One request and its answer (inspect.Event).
public sealed class Exchange
{
    public sealed class Match
    {
        [JsonPropertyName("rule")] public string Rule { get; set; } = "";
        [JsonPropertyName("count")] public int Count { get; set; }
    }

    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    /// The connection it came on (FlowRecord.Conn).
    [JsonPropertyName("conn")] public long? Conn { get; set; }
    [JsonPropertyName("app")] public AppInfo App { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("host")] public string Host { get; set; } = "";
    [JsonPropertyName("method")] public string Method { get; set; } = "";
    [JsonPropertyName("path")] public string Path { get; set; } = "";
    [JsonPropertyName("status")] public int? Status { get; set; }
    [JsonPropertyName("sent")] public long Sent { get; set; }
    [JsonPropertyName("received")] public long Received { get; set; }
    [JsonPropertyName("done")] public bool Done { get; set; }
    /// The direction a content rule blocked (null: none).
    [JsonPropertyName("blocked")] public string? Blocked { get; set; }
    [JsonPropertyName("edited")] public bool? Edited { get; set; }
    [JsonPropertyName("matches")] public List<Match> Matches { get; set => field = value ?? []; } = [];
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// A person sent it, not the program.
    [JsonPropertyName("again")] public bool? Again { get; set; }
    /// It waited for a person: "waiting", "sent", "changed" or "stopped".
    [JsonPropertyName("held")] public string? Held { get; set; }
    [JsonPropertyName("req_headers")] public List<string> RequestHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("resp_headers")] public List<string> AnswerHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("req_body")] public string? RequestBody { get; set; }
    [JsonPropertyName("resp_body")] public string? AnswerBody { get; set; }
    /// What to draw of the above; an older helper does not say.
    [JsonPropertyName("parsed")] public ParsedExchange? Parsed { get; set; }

    // The names come from outside.
    [JsonIgnore] public string ShownMethod => Method.ControlsShown();
    [JsonIgnore] public string Place => (Host + Path).ControlsShown();
    [JsonIgnore] public bool IsFailed => !string.IsNullOrEmpty(Blocked) || !string.IsNullOrEmpty(Error);

    /// It waits for the person.
    [JsonIgnore] public bool IsWaiting => Held == "waiting" && !Done;

    /// Why there is less to see than one may expect. Not for one of the list,
    /// which has no contents.
    [JsonIgnore]
    public List<string> Missing
    {
        get
        {
            List<string> why = [];
            if (Held == "stopped") why.Add(Tr.T("You stopped this request, so there is no answer from the site."));
            else if (Blocked == "upload") why.Add(Tr.T("Snake blocked this request, so there is no answer from the site."));
            if (Done && RequestHeaders.Count == 0 && AnswerHeaders.Count == 0)
                why.Add(Tr.T("Its headers and bodies were not kept. Switch live traffic on before the request is made."));
            return why;
        }
    }

    /// Its row in the Activity list.
    [JsonIgnore] public string RowKey => $"request|{Id}";

    /// How it went: "200", "Blocked", "Failed".
    [JsonIgnore]
    public string Outcome =>
        IsWaiting ? Tr.T("Paused")
        : Held == "stopped" ? Tr.T("Stopped")
        : !string.IsNullOrEmpty(Blocked) ? Tr.T("Blocked")
        : !string.IsNullOrEmpty(Error) ? Tr.T("Failed")
        : Status is > 0 and var s ? s.ToString(System.Globalization.CultureInfo.InvariantCulture)
        : Done ? Tr.T("No answer") : Tr.T("Waiting\u2026");

    public static string Size(long n) => Format.Bytes((ulong)Math.Max(0, n));

    /// "200 · 1.2 KB · changed by a rule".
    [JsonIgnore]
    public string Detail
    {
        get
        {
            var parts = new List<string> { Outcome };
            if (Done) parts.Add(Size(Received));
            if (Again == true) parts.Add(Tr.T("sent by you"));
            if (Held == "changed") parts.Add(Tr.T("changed by you"));
            else if (Edited == true) parts.Add(Tr.T("changed by a rule"));
            return string.Join(" \u00b7 ", parts);
        }
    }
}

/// What goes through intercepted connections (GET /v1/mitm/live), the
/// oldest first.
public sealed class LiveTraffic
{
    [JsonPropertyName("events")] public List<Exchange> Events { get; set => field = value ?? []; } = [];
    [JsonPropertyName("seq")] public long Seq { get; set; }
    [JsonPropertyName("content")] public bool Content { get; set; }
    /// The sites whose requests wait for the person.
    [JsonPropertyName("hold")] public List<string> Hold { get; set => field = value ?? []; } = [];

    [JsonIgnore] public int Waiting => Events.Count(e => e.IsWaiting);

    /// The person's text as sites: "example.com, *.example.org".
    public static List<string> Sites(string text) => [.. text.Split([',', ';', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries)];

    /// The most the helper keeps too.
    public const int Most = 200;

    /// Takes the answer to "what is new after this", unless another came
    /// meanwhile. True when there was something new.
    public bool Add(LiveTraffic more, long after)
    {
        if (after != Seq || (more.Events.Count == 0 && more.Seq == Seq && more.Content == Content && more.Hold.SequenceEqual(Hold))) return false;
        // A helper that started again counts from the beginning.
        if (more.Seq < after) Events = [];
        var at = new Dictionary<long, int>();
        for (var i = 0; i < Events.Count; i++) at[Events[i].Id] = i;
        foreach (var e in more.Events)
        {
            if (at.TryGetValue(e.Id, out var i)) Events[i] = e;
            else
            {
                at[e.Id] = Events.Count;
                Events.Add(e);
            }
        }
        if (Events.Count > Most) Events = Events.OrderBy(e => e.Id).TakeLast(Most).ToList();
        Seq = more.Seq;
        Hold = more.Hold;
        Switched(more.Content);
        return true;
    }

    /// Without the switch only what a content rule was for stays, as in the helper.
    public void Switched(bool on)
    {
        Content = on;
        if (on) return;
        Hold = [];
        Events = Events.Where(e => e.Matches.Count > 0).ToList();
    }

    /// The Activity list: connections (newest first) and requests (oldest
    /// first) as one, newest first. Each entry has a record or a request.
    public static List<(string Key, FlowRecord? Record, Exchange? Request)> Among(IReadOnlyList<(FlowRecord Record, string Key)> rows, IReadOnlyList<Exchange> requests)
    {
        var all = new List<(string, FlowRecord?, Exchange?)>(rows.Count + requests.Count);
        var next = requests.Count - 1;
        foreach (var (r, key) in rows)
        {
            for (; next >= 0 && requests[next].Time >= r.Time; next--) all.Add((requests[next].RowKey, null, requests[next]));
            all.Add((key, r, null));
        }
        for (; next >= 0; next--) all.Add((requests[next].RowKey, null, requests[next]));
        return all;
    }
}

/// A request as the person edits it (inspect.Draft).
public sealed class RequestDraft
{
    [JsonPropertyName("method")] public string Method { get; set; } = "";
    [JsonPropertyName("url")] public string Url { get; set; } = "";
    [JsonPropertyName("headers")] public List<string> Headers { get; set => field = value ?? []; } = [];
    [JsonPropertyName("body")] public string Body { get; set; } = "";
    /// What Body is, unless it is all of it: "cut", "missing", "other" or "fixed".
    [JsonPropertyName("body_state")] public string? BodyState { get; set; }
    /// The request it was made from.
    [JsonPropertyName("from")] public long From { get; set; }

    /// The body goes as it is.
    [JsonIgnore] public bool IsBodyFixed => BodyState == "fixed";

    [JsonIgnore]
    public string? BodyNote => BodyState switch
    {
        null or "" => null,
        "cut" => Tr.T("Only the start of the body was kept. What you send is what is written here."),
        "missing" => Tr.T("The body was not kept. What you send is what is written here."),
        "other" => Tr.T("The body is not plain text, so some of it may not be as it was."),
        _ => Tr.T("The body goes as it is. It cannot be changed because it is long, compressed or not plain text."),
    };

    /// With what was typed, a header a line. A text box ends each line with
    /// "\r": a body that was not changed stays exactly as it was.
    public RequestDraft Typed(string method, string url, string headers, string body)
    {
        static string Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');
        var same = Lines(body) == Lines(Body);
        return new RequestDraft
        {
            Method = method, Url = url, Headers = [.. Lines(headers).Split('\n', StringSplitOptions.RemoveEmptyEntries)],
            Body = same ? Body : Body.Contains("\r\n") ? Lines(body).Replace("\n", "\r\n") : Lines(body),
            BodyState = BodyState, From = From,
        };
    }
}

/// What becomes of a request that waits (inspect.Answer).
public sealed class HeldAnswer
{
    [JsonPropertyName("stop")] public bool Stop { get; set; }
    /// null: it goes as it is.
    [JsonPropertyName("draft")] public RequestDraft? Draft { get; set; }
}

/// A command that sends a request once more. Loses: it is not all of it.
public sealed class CurlCommand
{
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("loses")] public bool? Loses { get; set; }
}

public partial interface IHelperApi
{
    Task<RequestDraft> RequestDraftAsync(long id, CancellationToken ct = default);
    /// Sends it the way that this computer's own would go. The answer is in the list.
    Task SendAgainAsync(RequestDraft draft, CancellationToken ct = default);
    /// Has requests to these sites wait, in place of those before. None: nothing waits.
    Task<LiveTraffic> HoldAsync(List<string> sites, CancellationToken ct = default);
    Task<LiveTraffic> LetGoAsync(long id, HeldAnswer answer, CancellationToken ct = default);
    Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default);
    /// A HAR file of this request (null: of all).
    Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default);
    Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default);
    /// The authority; it is made when interception is first switched on.
    Task<Authority> AuthorityAsync(CancellationToken ct = default);
    Task<Authority> NewAuthorityAsync(CancellationToken ct = default);
    /// Tries again the programs and sites that were left alone.
    Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default);
    /// The requests are looked at only while they are kept with their
    /// contents (quiet), so that opening the Activity page alone starts nothing.
    Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default);
    Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default);
    /// Looks at the requests and keeps their contents, or not.
    Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default);
    Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    private Task<T> Mitm<T>(HttpMethod method, string path, string? body, CancellationToken ct) where T : class =>
        Known(Call<T>(method, "/v1/mitm" + path, body, 15, ct), Tr.T("the running helper is older and cannot intercept HTTPS; update Snake there"));

    public Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default) => Mitm<InterceptionStatus>(HttpMethod.Get, "", null, ct);

    public Task<Authority> AuthorityAsync(CancellationToken ct = default) => Mitm<Authority>(HttpMethod.Get, "/ca", null, ct);

    public Task<Authority> NewAuthorityAsync(CancellationToken ct = default) => Mitm<Authority>(HttpMethod.Post, "/ca", null, ct);

    public Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default) => Mitm<InterceptionStatus>(HttpMethod.Delete, "/passed", null, ct);

    public Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default) => Mitm<LiveTraffic>(HttpMethod.Get, $"/live?quiet=1&after={after}", null, ct);

    public Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default) => Mitm<Exchange>(HttpMethod.Get, $"/live/{id}?parsed=1", null, ct);

    public Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Put, "/live?quiet=1", Json.Write(new Dictionary<string, bool> { ["content"] = on }), ct);

    public Task<RequestDraft> RequestDraftAsync(long id, CancellationToken ct = default) => Mitm<RequestDraft>(HttpMethod.Get, $"/live/{id}/request", null, ct);

    public Task SendAgainAsync(RequestDraft draft, CancellationToken ct = default) => Mitm<Dictionary<string, long>>(HttpMethod.Post, "/send", Json.Write(draft), ct);

    public Task<LiveTraffic> HoldAsync(List<string> sites, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Put, "/hold?quiet=1", Json.Write(new Dictionary<string, List<string>> { ["sites"] = sites }), ct);

    public Task<LiveTraffic> LetGoAsync(long id, HeldAnswer answer, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Post, $"/live/{id}/go?quiet=1", Json.Write(answer), ct);

    // cmd: the way that Windows' own command line reads it.
    public Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default) => Mitm<CurlCommand>(HttpMethod.Get, $"/live/{id}/curl?shell=cmd", null, ct);

    public Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default) =>
        Known(Send(HttpMethod.Get, "/v1/mitm/har?" + string.Join("&", new[] { id is null ? null : $"id={id}", logins ? "logins=1" : null }.OfType<string>()), null, 60, ct),
            Tr.T("the running helper is older and cannot intercept HTTPS; update Snake there"));

    public Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default) => Mitm<LiveTraffic>(HttpMethod.Delete, "/live?quiet=1", null, ct);
}
