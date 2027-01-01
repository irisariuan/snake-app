using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace SnakeKit;

// Extensions: scripts that a person wrote and that rules ask (snake-core
// shared/extension, daemon/extensions.go). The code is in the settings;
// whether it may run is decided on each device, for each version of it.

/// The code of an extension, as saved (snake-core config.Extension).
public sealed class ExtensionCode
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    /// Set: it came with the policies of a router that this device follows,
    /// and changes on the router only.
    [JsonPropertyName("from")] public Origin? From { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// The most that the helper takes, in bytes.
    public const int Most = 256 << 10;

    /// What a new one begins with. (The source can have Windows line ends.)
    public static readonly string Start = """
        // Rule: extension:NAME
        function connection(c) {
          // c.names, c.address, c.port, c.app, c.network, c.hour, c.weekday
          return c.names.some(n => n.endsWith("example.com"));
        }

        """.ReplaceLineEndings("\n");

    /// The same for a rule of a MITM tab.
    public static readonly string StartMessages = """
        // MITM rule: extension:example.com;run:NAME
        function request(r) {
          // r.url, r.method, r.headers, r.body
          delete r.headers["x-tracking"];
        }

        function answer(a) {
          // a.url, a.status, a.headers, a.body (null: not text, or too long)
          if (a.body !== null) a.body = a.body.replace("old", "new");
        }

        """.ReplaceLineEndings("\n");

    /// The same for the messages of a WebSocket.
    public static readonly string StartSocket = """
        // MITM rule: extension[part=message]:example.com;run:NAME
        function websocket(m) {
          // m.url, m.sent (true: by the app), m.text (null: not text, or too long)
          if (m.text !== null && !m.sent) m.text = m.text.replace("old", "new");
        }

        """.ReplaceLineEndings("\n");

    /// One that no rule asks.
    public static readonly string StartTimer = """
        // Runs by itself: no rule is needed.
        // @timer tidy every 10m
        function timer(t) {
          // t.name, t.hour, t.minute, t.weekday
          log(t.name + " at " + t.hour + ":" + t.minute);
        }

        """.ReplaceLineEndings("\n");

    /// Names of its own for the rules in Hiss.
    public static readonly string StartNames = """
        // In the rules of a policy, below the line @rules 2.1:
        //   use is_late, seen from extension "NAME"
        //   var busy = false
        //   on seen -> set($busy, true, for: 1h)
        //   extension("NAME") -> drop
        //   games.example and (is_late(22) or $busy) -> drop
        // @function is_late(hour: number): boolean
        // @trigger seen
        function is_late(c, hour) {
          return c.hour >= hour;
        }

        // The line extension("NAME") asks this, and so seen can start.
        function connection(c) {
          if (c.names.includes("lessons.example")) start("seen");
          return false;
        }

        """.ReplaceLineEndings("\n");

    // As snake-hiss match.CheckExtensionName.
    private static bool Begins(Rune r) => Rune.IsLetter(r) || Rune.IsNumber(r);

    private static bool Fits(Rune r) => Begins(r) || r.Value is '.' or '_' or '-' ||
        Rune.GetUnicodeCategory(r) is UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark;

    /// Why a name cannot be (null: it can).
    public static string? NameProblem(string name) =>
        name.Length == 0 ? Tr.T("Give the extension a name.")
        : !name.EnumerateRunes().All(Fits) || !Begins(name.EnumerateRunes().First()) ? Tr.T("The name can have only letters, digits, dots, - and _, and begins with a letter or digit.")
        : Encoding.UTF8.GetByteCount(name) > 64 ? Tr.T("The name is too long.")
        : null;

    /// Names with the same key are the same name.
    public static string Key(string name) => name.ToLowerInvariant();

    /// As it is typed in a rule: a file can have its é in two parts.
    internal static string Composed(string name) => name.Normalize(NormalizationForm.FormC);

    /// A name for the file.
    public static string NameOf(string file)
    {
        var stem = Composed(file.Split('.').FirstOrDefault(p => p.Length > 0) ?? "");
        var name = new StringBuilder();
        foreach (var r in stem.EnumerateRunes())
        {
            var fits = Fits(r) ? r : new Rune('-');
            if (name.Length == 0 && !Begins(fits)) continue;
            if (Encoding.UTF8.GetByteCount(name.ToString()) + fits.Utf8SequenceLength > 64) break;
            name.Append(fits.ToString());
        }
        return name.ToString();
    }

    /// The text of a file.
    public static async Task<string> FromFile(string path)
    {
        // Not read when it is too long.
        if (new FileInfo(path).Length > Most) throw new IOException(Tr.T("The file is too long: 256 KB are the most."));
        try { return new UTF8Encoding(false, true).GetString(await File.ReadAllBytesAsync(path)).TrimStart('\uFEFF'); }
        catch (DecoderFallbackException) { throw new IOException(Tr.T("The file is not text.")); }
    }
}

/// An extension as the helper of this computer has it.
public sealed class ExtensionInfo
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("allowed")] public bool Allowed { get; set; }
    /// Until when it rests, after it failed several times in a row.
    [JsonPropertyName("paused")] public DateTimeOffset? Paused { get; set; }
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    /// The version that was allowed before, if that is another one.
    [JsonPropertyName("before")] public string? Before { get; set; }
    /// Why its last answer is missing.
    [JsonPropertyName("problem")] public string? Problem { get; set; }
    /// What it asks for beyond its answers.
    [JsonPropertyName("wishes")] public List<ExtensionWish> Wishes { get; set => field = value ?? []; } = [];
    /// It could know more than the person was told: it reaches no site and
    /// changes no page until it is allowed again.
    [JsonPropertyName("closed")] public bool? Closed { get; set; }
    /// It only watches: it changes nothing, and its log says what it would.
    /// Of changed code: it did before.
    [JsonPropertyName("watch")] public bool? Watch { get; set; }

    [JsonIgnore] public bool HasSwitches => Wishes.Any(w => w.HasSwitch);
    [JsonIgnore] public bool HasStorage => Wishes.Any(w => w.Kind is "storage" or "shared");
}

/// Something that the code asks for at its top, with a switch of its own.
public sealed class ExtensionWish
{
    /// What the switch is called for the helper.
    [JsonPropertyName("door")] public string Door { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    /// In the helper's words.
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("open")] public bool? Open { get; set; }

    /// Not a site that the network leaves out: that counts in any case.
    [JsonIgnore] public bool HasSwitch => Kind != "except";
    [JsonIgnore] public string Shown => Tr.Said(Text).ControlsShown();
}

/// Something that an extension can know. The app hands it back as it came.
public sealed record ExtensionMark([property: JsonPropertyName("what")] string What, [property: JsonPropertyName("from")] string From);

/// What the person allows beside the code: the doors that are open (all
/// others are closed), and what they were told that it could know. Watch: it
/// runs, but changes nothing. An older helper lets it count all the same, so
/// this is only offered where the helper knows "extensions_watch".
public sealed record ExtensionGrant(List<string> Open, List<ExtensionMark> Told, bool Watch = false);

/// What is stored under one name, for the person to look at.
public sealed class ExtensionStorage
{
    public sealed class Entry
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("value")] public string Value { get; set; } = "";
        [JsonPropertyName("cut")] public bool? Cut { get; set; }

        [JsonIgnore] public string Shown => Name.ControlsShown() + "\n" + Value.ControlsShown() + (Cut == true ? "\u2026" : "");
    }

    [JsonPropertyName("area")] public string Area { get; set; } = "";
    /// Of a shared one.
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("size")] public int Size { get; set; }
    [JsonPropertyName("count")] public int Count { get; set; }
    /// The first ones, long ones cut.
    [JsonPropertyName("values")] public List<Entry> Values { get; set => field = value ?? []; } = [];
    /// What may be in it of what extensions were told, in the helper's words.
    [JsonPropertyName("holds")] public List<string> Holds { get; set => field = value ?? []; } = [];

    public ExtensionStorage Emptied() => new() { Area = Area, Name = Name };

    [JsonIgnore] public string Title => string.IsNullOrEmpty(Name) ? Tr.T("Its own storage") : Tr.F($"Shared storage \u201c{Name.ControlsShown()}\u201d");

    [JsonIgnore]
    public string Detail => Count == 0 ? Tr.T("Nothing in it")
        : (Count == 1 ? Tr.T("1 value") : Tr.F($"{Count} values")) + $" \u00b7 {(Size + 1023) / 1024} KB";
}

/// A line of code or of a message, with what changed. The helper worded it
/// so that nothing in it is hidden. Kind: "+" new, "-" gone, null it stayed.
public sealed class ShownLine
{
    [JsonPropertyName("kind")] public string? Kind { get; set; }
    [JsonPropertyName("number")] public int? Number { get; set; }
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("odd")] public bool? Odd { get; set; }
    /// The colours of Text.
    [JsonPropertyName("parts")] public List<RulePart> Parts { get; set => field = value ?? []; } = [];
}

/// The code for the person who may allow it. Code is what to allow.
public sealed class ShownCode
{
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    [JsonPropertyName("lines")] public List<ShownLine> Lines { get; set => field = value ?? []; } = [];
    [JsonPropertyName("wishes")] public List<ExtensionWish> Wishes { get; set => field = value ?? []; } = [];
    /// What it could come to know with all of them on, for the grant, and in
    /// words. Only of one that could pass it on: to the sites of its network,
    /// or, with Pages, to those whose pages it changes.
    [JsonPropertyName("knows")] public List<ExtensionMark> Knows { get; set => field = value ?? []; } = [];
    [JsonPropertyName("say")] public List<string> Say { get; set => field = value ?? []; } = [];
    [JsonPropertyName("pages")] public bool? Pages { get; set; }
    /// As ExtensionInfo.Watch.
    [JsonPropertyName("watch")] public bool? Watch { get; set; }

    [JsonIgnore] public bool HasSwitches => Wishes.Any(w => w.HasSwitch);

    /// The words above Say.
    [JsonIgnore]
    public string Warning => !Wishes.Any(w => w.Kind == "network") ? Tr.T("With all of it on, it could know this, and send it to the sites whose pages it changes:")
        : Pages == true ? Tr.T("With all of it on, it could know this, and send it to the sites named above or to those whose pages it changes:")
        : Tr.T("With all of it on, it could know this, and send it to the sites named above:");

    [JsonIgnore] public bool Changed => Lines.Any(l => !string.IsNullOrEmpty(l.Kind));
    [JsonIgnore] public bool Odd => Lines.Any(l => l.Odd == true);
}

/// Problem: it says why an answer is missing. Would: what one that only
/// watches would have done. Else the script wrote it.
public sealed class ExtensionLogLine
{
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("problem")] public bool? Problem { get; set; }
    [JsonPropertyName("would")] public bool? Would { get; set; }

    [JsonIgnore] public string Shown => $"{Time.ToLocalTime():T}  {(Problem == true ? Format.Sentence(Text) : Would == true ? Tr.Said(Text) : Text).ControlsShown()}";
}

/// What came of code that was only looked at.
public sealed class ExtensionTrial
{
    public sealed class Functions
    {
        [JsonPropertyName("functions")] public List<string> Names { get; set => field = value ?? []; } = [];

        /// Whether there is one that can be asked about something that was there.
        [JsonIgnore] public bool CanTry => Names.Any(n => n is "connection" or "request" or "answer");
    }

    public sealed class Verdict
    {
        [JsonPropertyName("yes")] public bool? Yes { get; set; }
        [JsonPropertyName("block")] public bool? Block { get; set; }
        [JsonPropertyName("word")] public string? Word { get; set; }
    }

    public sealed class Change
    {
        [JsonPropertyName("block")] public bool? Block { get; set; }
        [JsonPropertyName("reply")] public bool? Reply { get; set; }
    }

    public sealed class Failure
    {
        [JsonPropertyName("message")] public string Message { get; set; } = "";
        /// From 1; null or 0: not known.
        [JsonPropertyName("line")] public int? Line { get; set; }

        [JsonIgnore]
        public string Shown
        {
            get
            {
                var what = Tr.Said(Message.ControlsShown());
                return Line > 0 ? Tr.F($"Line {Line}: {what}") : what;
            }
        }
    }

    /// null: it does not run.
    [JsonPropertyName("info")] public Functions? Info { get; set; }
    [JsonPropertyName("verdict")] public Verdict? Said { get; set; }
    [JsonPropertyName("change")] public Change? Did { get; set; }
    [JsonPropertyName("lines")] public List<ShownLine> Lines { get; set => field = value ?? []; } = [];
    /// Why there is no body, or not all of it.
    [JsonPropertyName("body_state")] public string? BodyState { get; set; }
    [JsonPropertyName("edited")] public bool? Edited { get; set; }
    [JsonPropertyName("log")] public List<string> Log { get; set => field = value ?? []; } = [];
    [JsonPropertyName("error")] public Failure? Error { get; set; }

    /// What it answered, in a sentence (null: see Error).
    [JsonIgnore]
    public string? Outcome => this switch
    {
        { Error: not null } => null,
        { Said: { Block: true } } => Tr.T("It says \u201cblock\u201d: the connection is stopped."),
        { Said: { Yes: true } } => Tr.T("It says yes: a rule with this extension takes the connection."),
        { Said: { Word: { Length: > 0 } word } } => Tr.F($"It says \u201c{word.ControlsShown()}\u201d: a rule that asks for this word takes the connection."),
        { Said: not null } => Tr.T("It says no: a rule with this extension does not take the connection."),
        { Did: { Block: true } } => Tr.T("It stops this message."),
        { Did: { Reply: true } } => Tr.T("It answers in the site\u2019s place. The site gets nothing."),
        { Did: not null } => Lines.Any(l => !string.IsNullOrEmpty(l.Kind)) ? Tr.T("It changes this message:") : Tr.T("It changes nothing."),
        _ => null,
    };

    /// What to know about the body that it was tried with.
    [JsonIgnore]
    public string? BodyNote => BodyState switch
    {
        "cut" => Tr.T("Only the start of the body was kept, so it was tried with that."),
        "missing" => Tr.T("The body is not text, or was not kept, so it was tried without one."),
        "other" => Tr.T("The body is not text. An extension does not get it."),
        "long" => Tr.T("The body is too long. An extension does not get it."),
        _ => null,
    };
}

/// What code is asked about: a connection, or a request that is kept
/// (Answer: the site's answer to it).
public sealed record ExtensionSample(FlowRecord? Connection, long Request = 0, bool Answer = false);

public static class Extensions
{
    public static ExtensionCode? Extension(this ClientConfig c, string name)
    {
        var key = ExtensionCode.Key(name);
        return c.Extensions.FirstOrDefault(x => ExtensionCode.Key(x.Name) == key);
    }

    private const string NameEnds = @"(?![\p{L}\p{M}\p{N}_.-])";
    private const RegexOptions AnyCase = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;

    /// A rule of a policy that names an extension; its first group is what is
    /// in front of the name.
    private static Regex RuleAsking(string name) =>
        new(@"((?<![\p{L}\p{M}\p{N}_.-])extension(?:\s*\[[^\]]*\])?\s*:\s*)" + Regex.Escape(name) + NameEnds, AnyCase);

    /// The same in version 2: extension("name"), run("name") or
    /// use ... from extension "name", also with other arguments in
    /// front, over several lines or by a constant.
    private static Regex HissAsking(string name, string text)
    {
        var quoted = @"(['""]))" + Regex.Escape(name) + @"(?=\2)";
        var call = @"(?<![\p{L}\p{M}\p{N}_.$-])(?:extension|run)\s*\(";
        var constants = Regex.Matches(text, call + @"[^)]*?\$(\w+)").Select(m => m.Groups[1].Value).Distinct().ToList();
        var by = constants.Count == 0 ? "" : @"|(?<![\w$.-])const\s+(?:" + string.Join("|", constants) + @")\b[^=\n]*=\s*";
        return new("((?:" + call + @"\s*(?:(?!(?:name|extension)\b)\w+\s*:[^,()]*,\s*)*(?:(?:name|extension)\s*:\s*)?|(?<![\p{L}\p{M}\p{N}_.$-])from\s+extension\s*" + by + ")" + quoted, AnyCase);
    }

    /// Its rules may name an extension: in version 2 rather once too often, so
    /// that none that is in use goes away.
    private static bool Names(this Policy p, string name)
    {
        return p.InHiss() ? NamedInHiss(p.Domains, name) : p.Domains.Any(RuleAsking(name).IsMatch);
    }

    private static bool NamedInHiss(List<string> rules, string name)
    {
        var said = string.Join("\n", rules.Where(l => !l.TrimStart().StartsWith('#')));
        return Regex.IsMatch(said, @"(?<![\p{L}\p{M}\p{N}_.$-])(?:(?:extension|run)\s*\(|from\s+extension\b)", AnyCase) && Regex.IsMatch(said, @"(['""])" + Regex.Escape(name) + @"\1", AnyCase);
    }

    internal static bool Asks(this Policy p, ExtensionCode x) => p.Names(x.Name);

    /// Gives an extension another name in the rules of a policy.
    public static void AskInstead(this Policy p, string old, string now)
    {
        if (p.InHiss())
        {
            var text = string.Join("\n", p.Domains);
            p.Domains = [.. HissAsking(old, text).Replace(text, m => m.Groups[1].Value + now).Split('\n')];
            return;
        }
        var rule = RuleAsking(old);
        p.Domains = p.Domains.ConvertAll(d => rule.Replace(d, m => m.Groups[1].Value + now));
    }

    /// The policies whose rules name an extension.
    public static List<Policy> PoliciesAsking(this ClientConfig c, string name)
    {
        var runs = new Regex(@";\s*run:\s*[""']?" + Regex.Escape(name) + NameEnds, AnyCase);
        return [.. c.Policies.Where(p => p.Names(name) || (Hiss.Is(p.Mitm) ? NamedInHiss(p.Mitm, name) : p.Mitm.Any(runs.IsMatch)))];
    }

    /// Saves an extension in place of the one it was (null: a new one).
    /// Why it cannot be; null: saved.
    public static string? SaveExtension(this ClientConfig c, ExtensionCode typed, string? old)
    {
        typed.Name = ExtensionCode.Composed(typed.Name.Trim());
        if (ExtensionCode.NameProblem(typed.Name) is { } no) return no;
        if (Encoding.UTF8.GetByteCount(typed.Code) > ExtensionCode.Most) return Tr.T("The code is too long: 256 KB are the most.");
        var was = old is null ? null : c.Extension(old);
        if (c.Extension(typed.Name) is { } other && other != was) return Tr.T("There is another extension with this name.");
        if (was is not null && ExtensionCode.Key(was.Name) != ExtensionCode.Key(typed.Name) && c.PoliciesAsking(was.Name).FirstOrDefault() is { } p)
            return Tr.F($"The policy \u201c{p.Name}\u201d uses this extension by its name, so the name has to stay.");
        if (was is null) c.Extensions.Add(typed);
        else c.Extensions[c.Extensions.IndexOf(was)] = typed;
        return null;
    }

    public static void RemoveExtension(this ClientConfig c, string name)
    {
        var key = ExtensionCode.Key(name);
        c.Extensions.RemoveAll(x => ExtensionCode.Key(x.Name) == key);
    }

    /// Where a line of a text with \n is, without its end. null: there is no
    /// such line, or nothing in it.
    public static (int Start, int End)? LineRange(string text, int line)
    {
        var start = 0;
        for (var i = 1; i < line; i++)
        {
            start = text.IndexOf('\n', start) + 1;
            if (start == 0) return null;
        }
        var end = text.IndexOf('\n', start);
        if (end < 0) end = text.Length;
        return end > start ? (start, end) : null;
    }
}

public partial interface IHelperApi
{
    Task<List<ExtensionInfo>> ExtensionsAsync(CancellationToken ct = default);
    Task<ShownCode> ShownCodeAsync(string name, CancellationToken ct = default);
    /// Lets it run with this code, or not any more (null). No grant: nothing
    /// that it asks for is open.
    Task<List<ExtensionInfo>> AllowExtensionAsync(string name, string? code, ExtensionGrant? grant = null, CancellationToken ct = default);
    Task<List<ExtensionStorage>> ExtensionStorageAsync(string name, CancellationToken ct = default);
    /// Deletes all that is in one of them.
    Task<List<ExtensionStorage>> EmptyExtensionStorageAsync(string name, string area, CancellationToken ct = default);
    Task<List<ExtensionLogLine>> ExtensionLogAsync(string name, CancellationToken ct = default);
    Task ClearExtensionLogAsync(string name, CancellationToken ct = default);
    /// Runs the code once, without asking its functions anything.
    Task<ExtensionTrial> CheckExtensionAsync(string code, CancellationToken ct = default);
    /// Asks code about something that was there. It has no effect.
    Task<ExtensionTrial> TryExtensionAsync(string code, ExtensionSample sample, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    private Task<T> Asked<T>(HttpMethod method, string path, object? body, CancellationToken ct) where T : class =>
        Known(Call<T>(method, "/v1/extensions" + path, body is null ? null : Json.Write(body), 15, ct), Tr.T("The Snake that runs the policies is older and has no extensions. Update it first."));

    private static string Place(string name) => "/" + Uri.EscapeDataString(name);

    public Task<List<ExtensionInfo>> ExtensionsAsync(CancellationToken ct = default) => Asked<List<ExtensionInfo>>(HttpMethod.Get, "", null, ct);

    public Task<ShownCode> ShownCodeAsync(string name, CancellationToken ct = default) => Asked<ShownCode>(HttpMethod.Get, Place(name) + "/lines", null, ct);

    public Task<List<ExtensionInfo>> AllowExtensionAsync(string name, string? code, ExtensionGrant? grant = null, CancellationToken ct = default) =>
        Asked<List<ExtensionInfo>>(code is null ? HttpMethod.Delete : HttpMethod.Post, Place(name) + "/allow", code is null ? null : new { code, open = grant?.Open ?? [], told = grant?.Told ?? [], watch = grant?.Watch ?? false }, ct);

    public Task<List<ExtensionStorage>> ExtensionStorageAsync(string name, CancellationToken ct = default) => Asked<List<ExtensionStorage>>(HttpMethod.Get, Place(name) + "/storage", null, ct);

    public Task<List<ExtensionStorage>> EmptyExtensionStorageAsync(string name, string area, CancellationToken ct = default) =>
        Asked<List<ExtensionStorage>>(HttpMethod.Delete, Place(name) + "/storage?area=" + Uri.EscapeDataString(area), null, ct);

    public Task<List<ExtensionLogLine>> ExtensionLogAsync(string name, CancellationToken ct = default) => Asked<List<ExtensionLogLine>>(HttpMethod.Get, Place(name) + "/log", null, ct);

    public Task ClearExtensionLogAsync(string name, CancellationToken ct = default) => Asked<object>(HttpMethod.Delete, Place(name) + "/log", null, ct);

    public Task<ExtensionTrial> CheckExtensionAsync(string code, CancellationToken ct = default) => Asked<ExtensionTrial>(HttpMethod.Post, "/check", new { code }, ct);

    public Task<ExtensionTrial> TryExtensionAsync(string code, ExtensionSample s, CancellationToken ct = default) => Asked<ExtensionTrial>(HttpMethod.Post, "/try", s.Connection is { } r
        ? new { code, record = new { time = r.Time, name = r.Name, reverse_name = r.ReverseName, dst = r.Dst, network = r.Network, lookup = r.Lookup, app = r.App } }
        : new { code, live = s.Request, function = s.Answer ? "answer" : "request" }, ct);
}
