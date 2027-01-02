using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace SnakeKit;

/// HTTPS interception (config.MITM in snake-core): Snake answers the
/// connections to listed sites itself, with certificates of an authority
/// that only this computer has, and opens its own connections to the sites.
public sealed class Interception
{
    /// Null when off, as the helper leaves it out.
    [JsonPropertyName("on")] public bool? On { get; set; }
    /// Only sites whose name can be hidden (ECH) are opened: an earlier
    /// setting, which can only be taken back.
    [JsonPropertyName("ech_only")] public bool? EchOnly { get; set; }
    /// The site's name goes on as the program sent it, instead of hidden
    /// (ECH) where the site can do that.
    [JsonPropertyName("ech_as_sent")] public bool? EchAsSent { get; set; }
    /// Listed sites are opened also where the program hides their name (ECH).
    [JsonPropertyName("open_ech")] public bool? OpenEch { get; set; }
    /// Refuse the connections of programs that do not accept the
    /// certificate, instead of leaving them alone.
    [JsonPropertyName("block_refused")] public bool? BlockRefused { get; set; }
    /// How much of one body live traffic keeps, in bytes: 0 the start, below
    /// 0 all. Sent also as 0: without the field the helper keeps the one it has.
    [JsonPropertyName("keep_bodies")] public long? KeepBodies { get; set; }
    /// Requests are noted only while an app shows them. Sent also as false:
    /// without the field the helper keeps the one it has.
    [JsonPropertyName("only_watched")] public bool? OnlyWatched { get; set; }
    /// Rules that come from elsewhere, a followed router or the web address of
    /// a list, are used without the person's yes. What waits already goes on
    /// waiting. Sent also as false: without the field the helper keeps the one
    /// it has.
    [JsonPropertyName("accept_incoming")] public bool? AcceptIncoming { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// The choices for KeepBodies, and one that is none of them.
    [JsonIgnore]
    public List<(long Value, string Name)> KeptChoices
    {
        get
        {
            List<(long Value, string Name)> all = [(0, Tr.T("The start (64 KB)")), (1L << 20, "1 MB"), (10L << 20, "10 MB"), (100L << 20, "100 MB"), (1L << 30, "1 GB"), (-1, Tr.T("Unlimited"))];
            var now = KeepBodies ?? 0;
            if (all.All(x => x.Value != now)) all.Add((now, Exchange.Size(now)));
            return all;
        }
    }

    [JsonIgnore] public bool IsEmpty => KeepBodies is null && OnlyWatched is null && AcceptIncoming is null && On != true && EchOnly != true && EchAsSent != true && OpenEch != true && BlockRefused != true && Extra is not { Count: > 0 };

    /// The lines of a text box (WinUI ends them with \r, Shift+Enter with \v) that hold something.
    public static List<string> Lines(string text) =>
        text.Split(['\r', '\n', '\v'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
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
    /// Names; each covers its subdomains, "*" is every site, "!name" is left
    /// out. Each optionally with a path.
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

/// The MITM tab of a policy.
public static class PolicySites
{
    /// Takes the editor's text. Rules that wait go on waiting: only the
    /// button in the tab is a yes.
    public static void SetSites(this Policy p, string text)
    {
        // In version 2 they stay as they are written.
        p.Mitm = !Hiss.Is(text) ? Interception.Lines(text) : Hiss.OnlyHeader(Hiss.Lines(text)) ? [] : Hiss.Lines(text);
        if (!p.HasMitm()) p.MitmHeld = null;
    }

    public static bool SameSites(this Policy a, Policy b) => a.Mitm.SequenceEqual(b.Mitm) && Json.Write(a.Content) == Json.Write(b.Content) && a.MitmLists.SequenceEqual(b.MitmLists) && a.MitmAuto == b.MitmAuto && a.MitmHeld == true == (b.MitmHeld == true);

    /// Something of its MITM tab is set, or stands in its one text. Its rule lists are not looked at.
    public static bool HasMitm(this Policy p) => p.MitmAuto || p.Mitm.Count + p.Content.Count + p.MitmLists.Count > 0 || p.InOneText() && Hiss.MayHaveMitm(p.Domains);

    public static bool HasSites(this Policy p) => p.InOneText() ? Hiss.MayHaveMitm(p.Domains) : Hiss.Is(p.Mitm) ? Hiss.Count(p.Mitm) > 0 : p.Mitm.Exists(l => !l.StartsWith('#'));

    /// What can wait for a yes: MITM rules, its own and those of its rule lists, and redirects.
    public static bool CanWait(this ClientConfig c, Policy p) =>
        p.HasSites() || p.Content.Count + p.MitmLists.Count > 0 || c.HasPlacedMitm(p) || p.MitmAuto && c.Redirects(p).Count > 0;

    /// The rules of a list changed, and the person did not say yes to its MITM rules: they
    /// wait in the policies that use it. The helper goes on with those from before, and has
    /// nothing wait where none is new.
    public static void HoldList(this ClientConfig c, string list)
    {
        if (c.FindList(list) is not { } l || !Hiss.MayHaveMitm(l.Domains)) return;
        foreach (var p in c.Asking(list)) p.MitmHeld = true;
    }

    /// A policy is saved from an editor that showed the settings as they were then. MITM rules
    /// that came into its rule lists since, or began to wait, were not shown in it: they wait.
    public static void HoldUnseen(this ClientConfig now, Policy p, ClientConfig shown)
    {
        if (!p.IsInHiss()) return;
        bool Waits(ClientConfig c) => c.Policies.Find(x => x.Id == p.Id)?.MitmHeld == true;
        if (Waits(now) && !Waits(shown) || p.Lists.Exists(n => now.FindList(n) is { } l && Hiss.MayHaveMitm(l.Domains) && !(shown.FindList(n)?.Domains ?? []).SequenceEqual(l.Domains)))
            p.MitmHeld = true;
    }

    /// The policies that use a list's MITM rules, and do not wait for a yes already.
    public static List<Policy> Asking(this ClientConfig c, string list) => c.PoliciesWithList(list).FindAll(p => p.From is null && p.IsInHiss() && p.MitmHeld != true);

    /// The policies whose rules came from elsewhere and are not used until
    /// the person says yes.
    public static List<Policy> PoliciesWaiting(this ClientConfig c) => c.Policies.FindAll(p => p.MitmHeld == true && c.CanWait(p));

    /// The redirect: rules of a policy, those in its rule lists too. With a yes to its MITM rules
    /// Snake shows where these lead under the old name.
    public static List<string> Redirects(this ClientConfig c, Policy p) =>
        [.. new[] { p.Domains }.Concat(p.Lists.Select(n => c.RuleLists.Find(l => l.Name == n)?.Domains ?? []))
            .SelectMany(rules => rules.Where(Hiss.Is(rules)
                ? l => !l.TrimStart().StartsWith('#') && Regex.IsMatch(l, @"(?<![\w.$-])redirect\s*\(")
                : l => Regex.IsMatch(l, @"redirect\s*[:\[]", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)))];

    /// It names no traffic: its MITM rules count for the connections that no policy takes.
    public static bool TakesNothing(this Policy p) =>
        p.AllTraffic != true && p.Apps.Count + p.ExcludeApps.Count + p.RuleCount() + p.Lists.Count == 0;
}

/// A site of a policy's rules that needs interception, and whether it is
/// intercepted (config.NeedSite): a redirect: rule shows another site under
/// its name, for which that one has no certificate.
public sealed class NeededSite
{
    [JsonPropertyName("rule")] public string Rule { get; set; } = "";
    [JsonPropertyName("site")] public string Site { get; set; } = "";
    [JsonPropertyName("state")] public string State { get; set; } = "";

    [JsonIgnore] public bool Intercepted => State is "listed" or "auto";

    /// Another device may have written it.
    [JsonIgnore]
    public string Title
    {
        get
        {
            var s = Site.Length > 0 ? Site : Rule;
            return (s.Length > 200 ? s[..200] : s).ControlsShown();
        }
    }

    /// What a newer helper says shows as it is.
    [JsonIgnore]
    public string Detail => State switch
    {
        "listed" => Tr.T("Intercepted: a rule of this tab names it"),
        "auto" => Tr.T("Intercepted by itself"),
        "needed" => Tr.T("Not intercepted: the browser will warn that the page is not secure"),
        "left_out" => Tr.T("Not intercepted: a rule of this tab leaves it out"),
        "address" => Tr.T("Not intercepted: this is an address, and Snake intercepts sites by name"),
        "held" => Tr.T("Not intercepted until you use the rules that came from elsewhere"),
        "off" => Tr.T("Not intercepted: HTTPS interception is off"),
        _ => State.ControlsShown(),
    };

    /// Those that need something of the person first, each once.
    public static List<NeededSite> Shown(IEnumerable<NeededSite> all) => [.. all.DistinctBy(s => (s.Title, s.State)).OrderBy(s => s.Intercepted)];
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
    /// "http" for a page without HTTPS; an older helper does not say.
    [JsonPropertyName("scheme")] public string? Scheme { get; set; }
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
    /// Snake answered it, not the site.
    [JsonPropertyName("faked")] public bool? Faked { get; set; }
    [JsonPropertyName("matches")] public List<Match> Matches { get; set => field = value ?? []; } = [];
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// A person sent it, not the program.
    [JsonPropertyName("again")] public bool? Again { get; set; }
    /// It waited for a person: "waiting", "sent", "changed" or "stopped".
    [JsonPropertyName("held")] public string? Held { get; set; }
    /// The same for its answer.
    [JsonPropertyName("held_answer")] public string? HeldAnswer { get; set; }
    [JsonPropertyName("req_headers")] public List<string> RequestHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("resp_headers")] public List<string> AnswerHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("req_body")] public string? RequestBody { get; set; }
    [JsonPropertyName("resp_body")] public string? AnswerBody { get; set; }
    /// What to draw of the above; an older helper does not say.
    [JsonPropertyName("parsed")] public ParsedExchange? Parsed { get; set; }
    /// Something was kept that looks different parsed and raw: a header, a
    /// body or a message. An address with parameters alone is not.
    [JsonIgnore]
    public bool HasRaw => Parsed is { } p && (RequestHeaders.Count > 0 || AnswerHeaders.Count > 0
        || p.RequestBody?.Raw.Count > 0 || p.AnswerBody?.Raw.Count > 0 || Messages.Any(m => m.Opens));
    /// It became a WebSocket, which is done when its connection ends.
    [JsonPropertyName("websocket")] public bool WebSocket { get; set; }
    /// Its answer comes, or came, bit by bit; an older helper does not say.
    [JsonPropertyName("stream")] public bool Stream { get; set; }
    /// The browser's extension told of it, and Snake saw nothing of it on the way.
    [JsonPropertyName("browser")] public ToldByBrowser? Browser { get; set; }
    [JsonPropertyName("msgs_sent")] public int MessagesSent { get; set; }
    [JsonPropertyName("msgs_received")] public int MessagesReceived { get; set; }
    /// The beginnings of the newest ones, the oldest first. A list has none.
    [JsonPropertyName("messages")] public List<SocketMessage> Messages { get; set => field = value ?? []; } = [];

    /// A WebSocket that goes on, maybe for hours.
    [JsonIgnore] public bool IsOpenSocket => WebSocket && !Done;
    /// More of its answer comes, maybe for as long.
    [JsonIgnore] public bool IsStreaming => Stream && !Done;
    [JsonIgnore] public bool StaysOpen => IsOpenSocket || IsStreaming;
    /// "200 · Streaming"
    [JsonIgnore] public string Progress => IsStreaming && !IsWaiting ? Outcome + " \u00b7 " + Tr.T("Streaming") : Outcome;
    [JsonIgnore] public int MessageCount => MessagesSent + MessagesReceived;

    /// The whole bodies, if more than the start is kept (SaveBodyAsync).
    [JsonPropertyName("req_whole")] public Whole? WholeRequest { get; set; }
    [JsonPropertyName("resp_whole")] public Whole? WholeAnswer { get; set; }
    /// Its headers and bodies are kept.
    [JsonPropertyName("has_content")] public bool? HasContent { get; set; }

    public sealed class Whole
    {
        [JsonPropertyName("size")] public long Size { get; set; }
        /// It was longer.
        [JsonPropertyName("cut")] public bool Cut { get; set; }
    }

    private static readonly (string In, string End)[] Ends = [("json", ".json"), ("html", ".html"), ("javascript", ".js"), ("css", ".css"), ("svg", ".svg"), ("xml", ".xml"), ("png", ".png"),
        ("jpeg", ".jpg"), ("gif", ".gif"), ("webp", ".webp"), ("mp4", ".mp4"), ("pdf", ".pdf"), ("zip", ".zip"), ("text/", ".txt")];

    /// A name for a file with a body. It is made of what comes from outside.
    public string FileName(bool sent)
    {
        var type = (sent ? RequestHeaders : AnswerHeaders).FirstOrDefault(h => h.StartsWith("content-type:", StringComparison.OrdinalIgnoreCase))?.ToLowerInvariant() ?? "";
        var name = string.Concat(Path.Split('?')[0].Split('/')[^1].Select(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '_' or '-' ? c : '_')).Trim('.');
        if (name.Length > 80) name = name[^80..].TrimStart('.');
        if (!sent && name.Contains('.')) return name;
        return (sent ? "request" : name.Length == 0 ? "answer" : name) + (Ends.FirstOrDefault(e => type.Contains(e.In)).End ?? ".bin");
    }

    // The names come from outside.
    [JsonIgnore] public string ShownMethod => Method.ControlsShown();
    [JsonIgnore] public string Place => (Host + Path).ControlsShown();
    [JsonIgnore] public string Address => (Scheme == "http" ? "http://" : "https://") + Place;
    [JsonIgnore] public bool IsFailed => !string.IsNullOrEmpty(Blocked) || !string.IsNullOrEmpty(Error);

    /// It waits for the person.
    [JsonIgnore] public bool IsWaiting => (Held == "waiting" || HeldAnswer == "waiting") && !Done;
    /// What waits is its answer.
    [JsonIgnore] public bool AnswerWaits => HeldAnswer == "waiting" && !Done;

    /// Why there is less to see than one may expect. Not for one of the list,
    /// which has no contents.
    [JsonIgnore]
    public List<string> Missing
    {
        get
        {
            if (Browser is not null) return [Tr.T("Your browser told Snake of this request. Snake did not see it itself, so there are no headers and bodies.")];
            List<string> why = [];
            if (Held == "stopped") why.Add(Tr.T("You stopped this request, so there is no answer from the site."));
            else if (Blocked == "upload") why.Add(Tr.T("Snake blocked this request, so there is no answer from the site."));
            else if (HeldAnswer == "stopped") why.Add(Tr.T("You stopped this answer, so the app did not get it."));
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
        : Held == "stopped" || HeldAnswer == "stopped" ? Tr.T("Stopped")
        : !string.IsNullOrEmpty(Blocked) ? Tr.T("Blocked")
        : !string.IsNullOrEmpty(Error) ? Tr.T("Failed")
        : IsOpenSocket ? Tr.T("Connected")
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
            if (WebSocket) parts.Add(MessageCount == 1 ? Tr.T("1 message") : Tr.F($"{MessageCount} messages"));
            if (Stream && !IsWaiting && Held != "stopped" && HeldAnswer != "stopped") parts.Add(Done ? Tr.T("Streamed") : Tr.T("Streaming"));
            if (Browser is not null)
            {
                if (!string.IsNullOrEmpty(Browser.Page)) parts.Add(Tr.F($"for {Browser.Page.ControlsShown()}"));
            }
            else if (Done || !WebSocket && Received > 0) parts.Add(Size(Received));
            if (Again == true) parts.Add(Tr.T("sent by you"));
            if (Held == "changed" || HeldAnswer == "changed") parts.Add(Tr.T("changed by you"));
            else if (Edited == true) parts.Add(Tr.T("changed by a rule"));
            if (Faked == true) parts.Add(Tr.T("a fake response"));
            return string.Join(" \u00b7 ", parts);
        }
    }
}

/// A message of a WebSocket (inspect.Message), of which a list has the start.
public sealed class SocketMessage
{
    /// Counts the messages of the connection.
    [JsonPropertyName("n")] public long N { get; set; }
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    /// By the app; otherwise by the site.
    [JsonPropertyName("sent")] public bool Sent { get; set; }
    /// "text", "binary" or "close", the goodbye of a side.
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("text")] public string? Text { get; set; }
    [JsonPropertyName("code")] public int Code { get; set; }
    [JsonPropertyName("blocked")] public bool Blocked { get; set; }
    [JsonPropertyName("edited")] public bool Edited { get; set; }

    /// There is more to see than its line.
    [JsonIgnore] public bool Opens => Kind != "close" && Size > 0;

    /// What a list shows of it.
    [JsonIgnore]
    public string Line
    {
        get
        {
            var text = (Text ?? "").ControlsShown();
            return Kind switch
            {
                "close" => string.Join(" \u00b7 ", new[] { Tr.T("Closed the connection"), Code == 0 ? "" : $"{Code}", text }.Where(x => x.Length > 0)),
                "binary" => Tr.T("Binary data"),
                _ => Size == 0 ? Tr.T("Empty message") : text,
            };
        }
    }

    /// "2 KB · Blocked".
    [JsonIgnore]
    public string Detail
    {
        get
        {
            var parts = new List<string> { Exchange.Size(Size) };
            if (Blocked) parts.Add(Tr.T("Blocked"));
            if (Edited) parts.Add(Tr.T("changed by a rule"));
            return string.Join(" \u00b7 ", parts);
        }
    }

    /// One message with what to draw of it.
    public sealed class Whole
    {
        [JsonPropertyName("parsed")] public ParsedExchange.Body? Parsed { get; set; }
    }
}

/// What goes through intercepted connections (GET /v1/mitm/live), the
/// oldest first.
public sealed class LiveTraffic
{
    [JsonPropertyName("events")] public List<Exchange> Events { get; set => field = value ?? []; } = [];
    [JsonPropertyName("seq")] public long Seq { get; set; }
    [JsonPropertyName("content")] public bool Content { get; set; }
    /// Requests that no rule was for stay without Content. An older helper
    /// does not say so, and removes them.
    [JsonPropertyName("stay")] public bool Stay { get; set; }
    /// The sites of which something waits for the person.
    [JsonPropertyName("hold")] public List<string> Hold { get; set => field = value ?? []; } = [];
    /// What of them: Requests, Answers or Both.
    [JsonPropertyName("hold_what")] public string HoldWhat { get; set => field = value ?? Requests; } = Requests;
    public const string Requests = "", Answers = "answers", Both = "both";

    [JsonIgnore] public int Waiting => Events.Count(e => e.IsWaiting);

    /// What waits, or what would, in words.
    [JsonIgnore]
    public string WaitingText
    {
        get
        {
            var answers = Events.Count(e => e.AnswerWaits);
            var requests = Waiting - answers;
            var sites = Hold is ["*"] ? Tr.T("all sites") : string.Join(", ", Hold).ControlsShown();
            return (requests, answers) switch
            {
                (0, 0) => HoldWhat switch
                {
                    Answers => Tr.F($"Answers of {sites} are paused."),
                    Both => Tr.F($"Requests to {sites} and their answers are paused."),
                    _ => Tr.F($"Requests to {sites} are paused."),
                },
                (1, 0) => Tr.T("1 request waits for you."),
                (_, 0) => Tr.F($"{requests} requests wait for you."),
                (0, 1) => Tr.T("1 answer waits for you."),
                (0, _) => Tr.F($"{answers} answers wait for you."),
                _ => Tr.F($"{requests + answers} requests and answers wait for you."),
            };
        }
    }

    /// The person's text as sites: "example.com, *.example.org".
    public static List<string> Sites(string text) => [.. text.Split([',', ';', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries)];

    /// The most the helper keeps too.
    public const int Most = 200;

    /// Takes the answer to "what is new after this", unless another came
    /// meanwhile. True when there was something new.
    public bool Add(LiveTraffic more, long after)
    {
        if (after != Seq || (more.Events.Count == 0 && more.Seq == Seq && more.Content == Content && more.Hold.SequenceEqual(Hold) && more.HoldWhat == HoldWhat)) return false;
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
        if (Events.Count > Most)
        {
            // As the helper does: a WebSocket or a stream that goes on stays,
            // but not more than half of the list is for those.
            var all = Events.OrderBy(e => e.Id).ToList();
            var open = all.Where(e => e.StaysOpen).TakeLast(Most / 2).ToList();
            var stay = open.Concat(all.Where(e => !e.StaysOpen).TakeLast(Most - open.Count)).Select(e => e.Id).ToHashSet();
            Events = all.Where(e => stay.Contains(e.Id)).ToList();
        }
        Seq = more.Seq;
        (Hold, HoldWhat) = (more.Hold, more.HoldWhat);
        Switched(more.Content, more.Stay);
        return true;
    }

    /// Without the switch what the browser told of goes, and with an older helper
    /// (not stay) all that no content rule was for, as in the helper.
    public void Switched(bool on, bool stay)
    {
        Content = on;
        if (on) return;
        (Hold, HoldWhat) = ([], Requests);
        Events = Events.Where(e => stay ? e.Browser is null : e.Matches.Count > 0).ToList();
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

/// What the helper made of a body so that it can be edited.
internal static class BodyFormats
{
    /// For one that it does not know, nothing is said.
    public static string? Note(string? format) =>
        format == "protobuf" ? Tr.T("This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes.") : null;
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
    /// "protobuf": Body is a text that stands for the bytes. It goes back as it came.
    [JsonPropertyName("body_format")] public string? BodyFormat { get; set; }
    /// The request it was made from.
    [JsonPropertyName("from")] public long From { get; set; }

    /// The body goes as it is.
    [JsonIgnore] public bool IsBodyFixed => BodyState == "fixed";

    [JsonIgnore]
    public string? BodyNote => BodyState switch
    {
        null or "" => BodyFormats.Note(BodyFormat),
        "cut" => Tr.T("Only the start of the body was kept. What you send is what is written here."),
        "missing" => Tr.T("The body is not text, or was not kept. What you send is what is written here."),
        "other" => Tr.T("The body is not plain text, so some of it may not be as it was."),
        _ => Tr.T("The body goes as it is. It cannot be changed because it is long, compressed or not plain text."),
    };

    /// With what was typed, a header a line. A text box ends each line with
    /// "\r": a body that was not changed stays exactly as it was.
    public RequestDraft Typed(string method, string url, string headers, string body) => new()
    {
        Method = method, Url = url, Headers = TypedLines(headers), Body = TypedBody(body, Body), BodyState = BodyState, BodyFormat = BodyFormat, From = From,
    };

    private static string Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');

    internal static List<string> TypedLines(string headers) => [.. Lines(headers).Split('\n', StringSplitOptions.RemoveEmptyEntries)];

    internal static string TypedBody(string body, string was) =>
        Lines(body) == Lines(was) ? was : was.Contains("\r\n") ? Lines(body).Replace("\n", "\r\n") : Lines(body);
}

/// The answer of a site as the person edits it (inspect.Reply).
public sealed class AnswerDraft
{
    [JsonPropertyName("status")] public int Status { get; set; } = 200;
    [JsonPropertyName("headers")] public List<string> Headers { get; set => field = value ?? []; } = [];
    [JsonPropertyName("body")] public string Body { get; set; } = "";
    [JsonPropertyName("body_state")] public string? BodyState { get; set; }
    /// As RequestDraft's.
    [JsonPropertyName("body_format")] public string? BodyFormat { get; set; }

    /// The body goes as it is.
    [JsonIgnore] public bool IsBodyFixed => BodyState == "fixed";

    [JsonIgnore]
    public string? BodyNote => IsBodyFixed
        ? Tr.T("The body goes as it is. It cannot be changed because it is long, still on its way or not plain text. Such an answer waits for 2 minutes at most.")
        : BodyFormats.Note(BodyFormat);

    /// With what was typed, as RequestDraft.Typed. null: the status is no number.
    public AnswerDraft? Typed(string status, string headers, string body) =>
        !int.TryParse(status.Trim(), System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var s) ? null
        : new() { Status = s, Headers = RequestDraft.TypedLines(headers), Body = RequestDraft.TypedBody(body, Body), BodyState = BodyState, BodyFormat = BodyFormat };
}

/// What becomes of an answer that waits (inspect.ReplyAnswer).
public sealed class HeldReply
{
    [JsonPropertyName("stop")] public bool Stop { get; set; }
    /// null: the app gets it as it is.
    [JsonPropertyName("answer")] public AnswerDraft? Answer { get; set; }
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
    /// Has what these sites are asked or answer (LiveTraffic.HoldWhat) wait, in
    /// place of what waited before. None: nothing waits.
    Task<LiveTraffic> HoldAsync(List<string> sites, string what = LiveTraffic.Requests, CancellationToken ct = default);
    Task<LiveTraffic> LetGoAsync(long id, HeldAnswer answer, CancellationToken ct = default);
    /// The answer that waits.
    Task<AnswerDraft> AnswerDraftAsync(long id, CancellationToken ct = default);
    Task<LiveTraffic> PassOnAsync(long id, HeldReply reply, CancellationToken ct = default);
    Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default);
    /// A HAR file of this request (null: of all).
    Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default);
    Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default);
    /// The sites of a policy, maybe one that is not saved, that need interception.
    Task<List<NeededSite>> NeededSitesAsync(Policy policy, CancellationToken ct = default);
    /// The parts of a fake: line (Fake is null: it cannot be read).
    Task<FakeLine> ReadFakeAsync(string line, CancellationToken ct = default);
    /// The line of a fake response, or in Error what is wrong with it.
    Task<FakeLine> WriteFakeAsync(FakeResponse fake, CancellationToken ct = default);
    Task<MadeRule> MakeRuleAsync(long id, RuleForm form, CancellationToken ct = default);
    /// Nothing is sent, saved or counted.
    /// of: the policy that they are of, for "*"; null for an older helper.
    Task<RuleTrial> TryRulesAsync(long id, List<string> lines, List<ContentRule> content, Policy? of = null, CancellationToken ct = default);
    /// The authority; it is made when interception is first switched on.
    Task<Authority> AuthorityAsync(CancellationToken ct = default);
    Task<Authority> NewAuthorityAsync(CancellationToken ct = default);
    /// Tries again the programs and sites that were left alone.
    Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default);
    /// While this is asked for, all requests are noted. quiet: only an older
    /// helper reads it, and notes them only while it keeps their contents.
    Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default);
    Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default);
    /// All that is kept of a WebSocket's message.
    Task<SocketMessage.Whole> MessageAsync(long id, long n, CancellationToken ct = default);
    /// Looks at the requests and keeps their contents, or not.
    Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default);
    Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default);
    /// Writes all that is kept of a body.
    Task SaveBodyAsync(long id, bool sent, Stream to, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    private Task<T> Mitm<T>(HttpMethod method, string path, string? body, CancellationToken ct) where T : class =>
        Known(Call<T>(method, "/v1/mitm" + path, body, 15, ct), Tr.T("the running helper is older and cannot intercept HTTPS; update Snake there"));

    public Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default) => Mitm<InterceptionStatus>(HttpMethod.Get, "", null, ct);

    public Task<List<NeededSite>> NeededSitesAsync(Policy policy, CancellationToken ct = default) => Mitm<List<NeededSite>>(HttpMethod.Post, "/needs", Json.Write(new { policy }), ct);

    public Task<FakeLine> ReadFakeAsync(string line, CancellationToken ct = default) => Mitm<FakeLine>(HttpMethod.Post, "/fake", Json.Write(new { line }), ct);

    public Task<FakeLine> WriteFakeAsync(FakeResponse fake, CancellationToken ct = default) => Mitm<FakeLine>(HttpMethod.Post, "/fake", Json.Write(new { fake }), ct);

    public Task<MadeRule> MakeRuleAsync(long id, RuleForm form, CancellationToken ct = default) => Mitm<MadeRule>(HttpMethod.Post, "/rule", Json.Write(new { id, make = form }), ct);

    public Task<RuleTrial> TryRulesAsync(long id, List<string> lines, List<ContentRule> content, Policy? of = null, CancellationToken ct = default) =>
        Mitm<RuleTrial>(HttpMethod.Post, "/try", of is null || !Hiss.Is(lines) && !lines.Exists(RuleMaking.IsLoneStar) ? Json.Write(new { id, lines, content }) : Json.Write(new { id, lines, content, policy = of }), ct);

    public Task<Authority> AuthorityAsync(CancellationToken ct = default) => Mitm<Authority>(HttpMethod.Get, "/ca", null, ct);

    public Task<Authority> NewAuthorityAsync(CancellationToken ct = default) => Mitm<Authority>(HttpMethod.Post, "/ca", null, ct);

    public Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default) => Mitm<InterceptionStatus>(HttpMethod.Delete, "/passed", null, ct);

    public Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default) => Mitm<LiveTraffic>(HttpMethod.Get, $"/live?quiet=1&after={after}", null, ct);

    public Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default) => Mitm<Exchange>(HttpMethod.Get, $"/live/{id}?parsed=1", null, ct);

    public Task<SocketMessage.Whole> MessageAsync(long id, long n, CancellationToken ct = default) => Mitm<SocketMessage.Whole>(HttpMethod.Get, $"/live/{id}/messages/{n}", null, ct);

    public Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Put, "/live?quiet=1", Json.Write(new Dictionary<string, bool> { ["content"] = on }), ct);

    public Task<RequestDraft> RequestDraftAsync(long id, CancellationToken ct = default) => Mitm<RequestDraft>(HttpMethod.Get, $"/live/{id}/request", null, ct);

    public Task SendAgainAsync(RequestDraft draft, CancellationToken ct = default) => Mitm<Dictionary<string, long>>(HttpMethod.Post, "/send", Json.Write(draft), ct);

    public Task<LiveTraffic> HoldAsync(List<string> sites, string what = LiveTraffic.Requests, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Put, "/hold?quiet=1", Json.Write(new { sites, what }), ct);

    public Task<LiveTraffic> LetGoAsync(long id, HeldAnswer answer, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Post, $"/live/{id}/go?quiet=1", Json.Write(answer), ct);

    public Task<AnswerDraft> AnswerDraftAsync(long id, CancellationToken ct = default) => Mitm<AnswerDraft>(HttpMethod.Get, $"/live/{id}/answer", null, ct);

    public Task<LiveTraffic> PassOnAsync(long id, HeldReply reply, CancellationToken ct = default) =>
        Mitm<LiveTraffic>(HttpMethod.Post, $"/live/{id}/answer?quiet=1", Json.Write(reply), ct);

    // cmd: the way that Windows' own command line reads it.
    public Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default) => Mitm<CurlCommand>(HttpMethod.Get, $"/live/{id}/curl?shell=cmd", null, ct);

    public Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default) =>
        Known(Send(HttpMethod.Get, "/v1/mitm/har?" + string.Join("&", new[] { id is null ? null : $"id={id}", logins ? "logins=1" : null }.OfType<string>()), null, 60, ct),
            Tr.T("the running helper is older and cannot intercept HTTPS; update Snake there"));

    public Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default) => Mitm<LiveTraffic>(HttpMethod.Delete, "/live?quiet=1", null, ct);

    private sealed class BodyPiece
    {
        [JsonPropertyName("data")] public byte[] Data { get; set => field = value ?? []; } = [];
        /// Where the next one begins (0: this is the last).
        [JsonPropertyName("next")] public long Next { get; set; }
    }

    public async Task SaveBodyAsync(long id, bool sent, Stream to, CancellationToken ct = default)
    {
        for (var from = 0L; ;)
        {
            var piece = await Mitm<BodyPiece>(HttpMethod.Get, $"/live/{id}/body?of={(sent ? "request" : "answer")}&from={from}", null, ct);
            await to.WriteAsync(piece.Data, ct);
            if ((from = piece.Next) <= 0) return;
        }
    }
}
