namespace SnakeKit;

/// Sample answers about HTTPS interception.
public sealed partial class DemoHelper
{
    private bool askedAgain, keepsContent, cleared;
    private int authorities;
    private List<string> pausedSites = [];
    private string pausedWhat = LiveTraffic.Requests;
    private string? held; // the sample request that waits
    private string? heldAnswer; // and the answer
    private bool sentAgain;
    private int changes;

    private static Interception SampleInterception() => new() { On = true };

    private static List<ContentRule> SampleContent() =>
    [
        new ContentRule { Name = "No ads", Sites = ["news.example/api"], Pattern = "\"ads\":true", Action = ContentRule.Replace, Replacement = "\"ads\":false" },
        new ContentRule { Name = "No tracking", Direction = ContentRule.Upload, Where = ContentRule.Url, Pattern = "/track?", Action = ContentRule.Block },
    ];

    private InterceptionStatus.Info SampleInfo() => new()
    {
        Subject = "Snake CA 3F2A", Fingerprint = (authorities % 2 == 0 ? "3F:2A" : "9C:41") + ":7B:10:55:E8:0D:C4", NotAfter = new DateTimeOffset(2036, 11, 28, 10, 0, 0, TimeSpan.Zero),
    };

    public Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default) => Task.FromResult(new InterceptionStatus
    {
        On = cfg.Mitm?.On == true, Ca = SampleInfo(),
        List = askedAgain ? [] :
        [
            new() { App = new AppInfo { Path = @"C:\Program Files\Bank\Bank.exe" }, Name = "api.example.com", Reason = "the app does not accept Snake's certificate", Blocked = cfg.Mitm?.BlockRefused },
        ],
    });

    // The marks of JSON are among those that values of lines have.
    private static readonly System.Text.Json.JsonSerializerOptions Plain = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    // Only the site, status and body.
    /// Only for plain names.
    public Task<List<NeededSite>> NeededSitesAsync(Policy policy, CancellationToken ct = default) =>
        Task.FromResult(cfg.Redirects(policy).ConvertAll(rule =>
        {
            var site = rule.Contains("->") ? rule.Split(' ')[0] : rule[(rule.IndexOf(':') + 1)..].Split(';')[0];
            var listed = policy.Mitm.Contains(site);
            return new NeededSite
            {
                Rule = rule, Site = site,
                State = policy.Mitm.Contains("!" + site) ? "left_out" : !listed && !policy.MitmAuto ? "needed"
                    : policy.MitmHeld == true ? "held" : cfg.Mitm?.On != true ? "off" : listed ? "listed" : "auto",
            };
        }));

    public Task<FakeLine> ReadFakeAsync(string line, CancellationToken ct = default)
    {
        var m = System.Text.RegularExpressions.Regex.Match(line, @"^fake(?:\[status=(\d+)\])?:([^;]+)(?:;body:("".*""))?$");
        return Task.FromResult(!m.Success ? new FakeLine() : new FakeLine
        {
            Fake = new() { Site = m.Groups[2].Value, Status = m.Groups[1].Success ? int.Parse(m.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture) : 200, Body = m.Groups[3].Success ? System.Text.Json.JsonSerializer.Deserialize<string>(m.Groups[3].Value) : null },
        });
    }

    public Task<FakeLine> WriteFakeAsync(FakeResponse fake, CancellationToken ct = default) => Task.FromResult(fake.Site.Length == 0
        ? new FakeLine { Error = "write one site, with a path if you like, as in example.com/api" }
        : new FakeLine { Line = "fake" + (fake.Status == 200 ? "" : $"[status={fake.Status}]") + ":" + fake.Site + (fake.Body is { } b ? ";body:" + System.Text.Json.JsonSerializer.Serialize(b, Plain) : "") });

    // Not as fine as the helper, which knows what a line can say.
    public Task<MadeRule> MakeRuleAsync(long id, RuleForm form, CancellationToken ct = default)
    {
        var site = id == 5 ? "example.com/cart" : "news.example/api/front";
        if (form.Whole) site = site[..site.IndexOf('/')];
        List<string> options = form.Kind == RuleForm.Change ? ["in=" + form.Direction] : [];
        if (form.Method.Length > 0) options.Add("method=" + form.Method);
        var head = (options.Count == 0 ? "" : $"[{string.Join(";", options)}]") + ":" + site;
        string Quoted(string s) => s.All(c => char.IsLetterOrDigit(c) || c == '-') ? s : System.Text.Json.JsonSerializer.Serialize(s, Plain);
        return Task.FromResult(form.Kind switch
        {
            RuleForm.Block => new MadeRule { Line = "drop" + head },
            RuleForm.Fake => new MadeRule { Fake = new() { Site = site, Methods = form.Method.Length > 0 ? [form.Method] : [], Type = "application/json", Body = "{\"title\":\"Hello\",\"ads\":false}" } },
            _ when !form.Remove && form.To.Length == 0 => new MadeRule { Error = "write what to put there, or choose to remove it" },
            _ when form.What == RuleForm.Header => new MadeRule { Line = "header" + head + (form.Remove ? ";delete:" + Quoted(form.Name) : ";set:" + Quoted($"{form.Name}: {form.To}")) },
            _ => new MadeRule { Line = (form.Remove ? "remove" : "replace") + head + $";{form.What}:" + Quoted(form.Find) + (form.Remove ? "" : ";to:" + Quoted(form.To)) },
        });
    }

    // Only sites alone, drop:, record: and fake: with a status and a body.
    private static ConvertedRules TabInHiss(string text)
    {
        var got = new ConvertedRules { Text = Hiss.Header + "\n" };
        foreach (var line in text.Split('\n'))
        {
            var m = System.Text.RegularExpressions.Regex.Match(line, @"^(?:(drop|record)|fake(?:\[status=(\d+)\])?):([^;\[\]]+)(?:;body:""([^""'\\]*)"")?$");
            var form = !m.Success ? line : m.Groups[1].Success ? $"{m.Groups[3].Value} -> {m.Groups[1].Value}"
                : $"{m.Groups[3].Value} -> fake('{m.Groups[4].Value}'" + (m.Groups[2].Success ? $", status: {m.Groups[2].Value})" : ")");
            if (!m.Success && (line.Contains(':') || line.Contains('[')))
            {
                form = "# not converted: " + line;
                got.Lost++;
                got.Notes.Add(new() { Rule = line, Text = "sample data does not have this rule in version 2", Lost = true });
            }
            got.Text += form + "\n";
        }
        return got;
    }

    // Whether a line is for the sample request, by its site and path alone.
    private static bool Fits(string line, long id)
    {
        var bare = line.Trim().TrimStart('!');
        var from = bare.IndexOf("]:") is >= 0 and var end ? end + 2 : bare.IndexOf(':') + 1;
        var parts = bare[from..].Split(';')[0].Split('/', 2);
        var (host, path) = id == 5 ? ("example.com", "cart") : ("news.example", "api/front");
        return (parts[0] == "*" || host == parts[0] || host.EndsWith("." + parts[0]) && parts[0].Length > 0) && (parts.Length == 1 || path.StartsWith(parts[1]));
    }

    // The first line with a command for it changes the sample answer, always the same way.
    public Task<RuleTrial> TryRulesAsync(long id, List<string> lines, List<ContentRule> content, Policy? of = null, CancellationToken ct = default)
    {
        // Like that in version 1, for what there is of it.
        if (Hiss.Is(lines)) lines = lines.ConvertAll(l => l.Trim() == Hiss.Header ? "" : System.Text.RegularExpressions.Regex.Replace(l, @"^(\S+)\s*->\s*(\w+).*$", "$2:$1"));
        var commands = lines.ConvertAll(l => l.Split(':', '[')[0]);
        var first = lines.FindIndex(l => l.Split(':', '[')[0] is "drop" or "fake" or "replace" or "remove" or "header" && Fits(l, id));
        var done = first < 0 ? "" : commands[first];
        return Task.FromResult(new RuleTrial
        {
            Opened = lines.Exists(l => l.Trim().Length > 0),
            Lines = [.. lines.Select((l, i) => new RuleTrial.Line { State = i == first ? "matched" : l.Trim().Length == 0 ? "blank" : !Fits(l, id) ? "other" : l.StartsWith('!') ? "leaves" : l.Contains(':') ? "unreached" : "opens" })],
            Content = content.ConvertAll(_ => new RuleTrial.Line { State = "none" }),
            Blocked = done == "drop" ? ContentRule.Upload : null, Faked = done == "fake",
            Changes = done is "" or "drop" ? [] : Json.Read<List<MessageChange>>(SampleChanged),
        });
    }

    // What the rule "No ads" did.
    private const string SampleChanged = """[{"of":"answer","part":"body","lines":[{"pieces":[{"text":"{"}]},{"pieces":[{"text":"  \"title\": \"Hello\","}]},{"kind":"old","pieces":[{"text":"  \"ads\": "},{"text":"true","changed":true},{"text":","}]},{"kind":"new","pieces":[{"text":"  \"ads\": "},{"text":"false","changed":true},{"text":","}]},{"pieces":[{"text":"  \"stories\": ["}]},{"pieces":[{"text":"    {"}]},{"kind":"skip","n":9}]}]""";

    public Task<Authority> AuthorityAsync(CancellationToken ct = default) => Task.FromResult(new Authority { Info = SampleInfo() });

    public Task<Authority> NewAuthorityAsync(CancellationToken ct = default)
    {
        authorities++;
        return AuthorityAsync(ct);
    }

    public Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default)
    {
        askedAgain = true;
        return InterceptionAsync(ct);
    }

    // The requests are there without the switch too.
    private long LiveSeq => 5 + changes;

    public Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default) => Task.FromResult(new LiveTraffic
    {
        Seq = LiveSeq, Content = keepsContent, Stay = true, Hold = pausedSites, HoldWhat = pausedWhat,
        Events = cleared || after == LiveSeq ? [] : [.. (held is null ? new[] { 1L, 2, 3, 4, 8 } : [1L, 2, 3, 4, 5, 8]).Concat(sentAgain ? [6L] : []).Concat(heldAnswer is not null ? [7L] : []).Select(id => Sample(id, false))],
    });

    public Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default) => Task.FromResult(Sample(id, keepsContent));

    public Task<SocketMessage.Whole> MessageAsync(long id, long n, CancellationToken ct = default) =>
        Task.FromResult(Json.Read<SocketMessage.Whole>(SampleMessages[Math.Clamp(n, 1, 4) - 1]));
    public Task SaveBodyAsync(long id, bool sent, Stream to, CancellationToken ct = default) => to.WriteAsync("sample"u8.ToArray(), ct).AsTask();

    public Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default)
    {
        keepsContent = on;
        if (!on) pausedSites = [];
        return LiveAsync(LiveSeq, ct);
    }

    public Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default)
    {
        cleared = true;
        return LiveAsync(LiveSeq, ct);
    }

    public Task<LiveTraffic> HoldAsync(List<string> sites, string what = LiveTraffic.Requests, CancellationToken ct = default)
    {
        (pausedSites, pausedWhat) = (sites, what);
        string? Now(string? was, bool waits) => waits && sites.Count > 0 ? "waiting" : was == "waiting" ? "sent" : was;
        (held, heldAnswer) = (Now(held, what != LiveTraffic.Answers), Now(heldAnswer, what != LiveTraffic.Requests));
        changes++;
        return LiveAsync(LiveSeq, ct);
    }

    public Task<LiveTraffic> LetGoAsync(long id, HeldAnswer answer, CancellationToken ct = default)
    {
        if (held != "waiting") throw new HelperException("this request is no longer waiting");
        held = answer.Stop ? "stopped" : answer.Draft is null ? "sent" : "changed";
        changes++;
        return LiveAsync(LiveSeq, ct);
    }

    public Task<AnswerDraft> AnswerDraftAsync(long id, CancellationToken ct = default) => heldAnswer != "waiting"
        ? throw new HelperException("this answer is no longer waiting")
        : Task.FromResult(new AnswerDraft { Headers = ["content-type: application/json", "x-cache: HIT"], Body = "{\"item\":7,\"price\":20}" });

    public Task<LiveTraffic> PassOnAsync(long id, HeldReply reply, CancellationToken ct = default)
    {
        if (heldAnswer != "waiting") throw new HelperException("this answer is no longer waiting");
        heldAnswer = reply.Stop ? "stopped" : reply.Answer is null ? "sent" : "changed";
        changes++;
        return LiveAsync(LiveSeq, ct);
    }

    public Task SendAgainAsync(RequestDraft draft, CancellationToken ct = default)
    {
        sentAgain = true;
        changes++;
        return Task.CompletedTask;
    }

    public Task<RequestDraft> RequestDraftAsync(long id, CancellationToken ct = default) => Task.FromResult(id == 5
        ? new RequestDraft { Method = "POST", Url = "https://example.com/cart", Headers = ["content-type: application/json", "cookie: session=7f3a"], Body = "{\"item\":7,\"count\":1}", From = id }
        : new RequestDraft { Method = "GET", Url = "https://news.example/api/front?page=1&lang=en", Headers = ["accept: application/json", "cookie: session=7f3a; theme=dark"], From = id });

    public Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default) =>
        Task.FromResult(new CurlCommand { Text = "curl --globoff --url \"https://news.example/api/front?page=1^&lang=en\" -H \"accept: application/json\"" });

    public Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default) =>
        Task.FromResult("""{"log":{"version":"1.2","creator":{"name":"Snake","version":"demo"},"entries":[]}}""");

    private Exchange Sample(long id, bool content)
    {
        var e = new Exchange { Id = id, Conn = id == 3 ? 2 : 1, Time = DateTimeOffset.Now, App = new AppInfo { Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, Method = "GET", Host = "example.com", Path = "/", Done = true, HasContent = keepsContent };
        switch (id)
        {
            case 1:
                (e.Host, e.Path, e.Status, e.Received, e.Edited) = ("news.example", "/api/front?page=1&lang=en", 200, 95, true);
                e.Matches = [new() { Rule = "No ads", Count = 2 }];
                break;
            case 2:
                (e.Host, e.Path, e.Status, e.Received) = ("news.example", "/logo.png", 200, 473);
                break;
            case 4:
                (e.Host, e.Path, e.Status, e.Received, e.Done) = ("chat.example", "/live", 101, 1108, false);
                (e.WebSocket, e.MessagesSent, e.MessagesReceived) = (true, 2, 2);
                break;
            case 5:
                (e.Method, e.Path, e.Held, e.Done, e.Status) = ("POST", "/cart", held, held != "waiting", held is "waiting" or "stopped" ? null : 200);
                break;
            case 6:
                (e.Host, e.Path, e.Status, e.Received, e.Again) = ("news.example", "/api/front?page=1&lang=en", 200, 95, true);
                break;
            case 7:
                (e.Path, e.Status, e.Received, e.HeldAnswer, e.Done) = ("/offer", 200, 21, heldAnswer, heldAnswer != "waiting");
                if (heldAnswer == "stopped") e.Blocked = ContentRule.Download;
                break;
            case 8:
                (e.Method, e.Host, e.Path, e.Status, e.Received, e.Stream, e.Done) = ("POST", "news.example", "/ask", 200, 73, true, false);
                break;
            default:
                (e.Method, e.Path, e.Blocked) = ("POST", "/track?id=7", ContentRule.Upload);
                e.Matches = [new() { Rule = "No tracking", Count = 1 }];
                break;
        }
        if (content)
        {
            var more = Json.Read<Exchange>(id switch { 1 or 6 => SampleNews, 2 => SamplePicture, 4 => SampleTalk, 5 => SampleWaiting, 7 => SampleOffer, 8 => SampleStream, _ => SampleBlocked });
            (e.RequestHeaders, e.RequestBody, e.AnswerHeaders, e.AnswerBody, e.Parsed, e.Messages) = (more.RequestHeaders, more.RequestBody, more.AnswerHeaders, more.AnswerBody, more.Parsed, more.Messages);
            (e.WholeRequest, e.WholeAnswer) = (more.WholeRequest, more.WholeAnswer);
            if (id == 1) e.Parsed!.Changes = Json.Read<List<MessageChange>>(SampleChanged);
        }
        return e;
    }

    // An answer that goes on.
    private const string SampleStream = """
        {"parsed":{"req_headers":[{"name":"Accept","value":"text/event-stream"},{"name":"Content-Type","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"text/event-stream"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"ask\""},{"text":": "},{"kind":"string","text":"\"Say hello\""},{"text":",\n  "},{"kind":"key","text":"\"stream\""},{"text":": "},{"kind":"word","text":"true\n"},{"text":"}"}]],"raw":["{\"ask\":\"Say hello\",\"stream\":true}"]},"resp_body":{"kind":"text","format":"SSE","blocks":[[{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\"Hello\""},{"text":"}\n\n"},{"kind":"key","text":"event"},{"text":": word\n"},{"kind":"key","text":"data"},{"text":": {"},{"kind":"key","text":"\"text\""},{"text":":"},{"kind":"string","text":"\" there\""},{"text":"}\n\n"}]],"raw":["event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n"]}},"req_body":"{\"ask\":\"Say hello\",\"stream\":true}","req_headers":["accept: text/event-stream","content-type: application/json"],"resp_body":"event: word\ndata: {\"text\":\"Hello\"}\n\nevent: word\ndata: {\"text\":\" there\"}\n\n","resp_headers":["content-type: text/event-stream"]}
        """;

    // A WebSocket's messages.
    private const string SampleTalk = """
        {"req_headers":["upgrade: websocket"],"resp_headers":["upgrade: websocket"],"parsed":{"req_headers":[{"name":"Upgrade","value":"websocket"}],"resp_headers":[{"name":"Upgrade","value":"websocket"}]},"messages":[
        {"n":1,"time":"2026-12-24T10:00:00Z","sent":true,"kind":"text","size":25,"text":"{\"type\":\"hello\",\"user\":7}"},
        {"n":2,"time":"2026-12-24T10:00:01Z","kind":"text","size":36,"text":"{\"type\":\"text\",\"text\":\"Hi Ada!\"}","edited":true},
        {"n":3,"time":"2026-12-24T10:00:04Z","sent":true,"kind":"text","size":17,"text":"{\"type\":\"typing\"}","blocked":true},
        {"n":4,"time":"2026-12-24T10:00:09Z","kind":"binary","size":1072}]}
        """;
    private static readonly string[] SampleMessages =
    [
        """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"hello\""},{"text":",\n  "},{"kind":"key","text":"\"user\""},{"text":": "},{"kind":"number","text":"7\n"},{"text":"}"}]],"raw":["{\"type\":\"hello\",\"user\":7}"]}}""",
        """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"text\""},{"text":",\n  "},{"kind":"key","text":"\"text\""},{"text":": "},{"kind":"string","text":"\"Hi Ada!\"\n"},{"text":"}"}]],"raw":["{\"type\":\"text\",\"text\":\"Hi Ada!\"}"]}}""",
        """{"parsed":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"type\""},{"text":": "},{"kind":"string","text":"\"typing\"\n"},{"text":"}"}]],"raw":["{\"type\":\"typing\"}"]}}""",
        """{"parsed":{"kind":"text","blocks":[[{"text":"00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"}]],"raw":["00000000  0a 05 53 6e 61 6b 65 10  2a 1a 03 01 02 03 00 ff  |..Snake.*.......|\n"],"cut":true}}""",
    ];

    // Two answers as the helper gives them.
    private const string SampleNews = """{"req_headers":["accept: application/json","cookie: session=7f3a; theme=dark"],"resp_headers":["cache-control: private, max-age=60","content-type: application/json"],"resp_whole":{"size":2411724},"resp_body":"{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}","parsed":{"query":[{"name":"page","value":"1"},{"name":"lang","value":"en"}],"req_headers":[{"name":"Accept","value":"application/json"},{"name":"Cookie","value":"session=7f3a; theme=dark","parts":[{"name":"session","value":"7f3a"},{"name":"theme","value":"dark"}]}],"resp_headers":[{"name":"Cache-Control","value":"private, max-age=60","parts":[{"name":"private"},{"name":"max-age","value":"60"}]},{"name":"Content-Type","value":"application/json"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"title\""},{"text":": "},{"kind":"string","text":"\"Hello\""},{"text":",\n  "},{"kind":"key","text":"\"ads\""},{"text":": "},{"kind":"word","text":"false"},{"text":",\n  "},{"kind":"key","text":"\"stories\""},{"text":": [\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"1"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"number","text":"4.5"},{"text":",\n      "},{"kind":"key","text":"\"by\""},{"text":": "},{"kind":"string","text":"\"Ada\"\n    "},{"text":"},\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"2"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"word","text":"null\n    "},{"text":"}\n  ]\n}"}]],"raw":["{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}"]}}}""";
    private const string SampleBlocked = """{"req_headers":["content-type: application/json"],"req_body":"{\"page\":\"front\",\"seconds\":42}","parsed":{"query":[{"name":"id","value":"7"}],"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"page\""},{"text":": "},{"kind":"string","text":"\"front\""},{"text":",\n  "},{"kind":"key","text":"\"seconds\""},{"text":": "},{"kind":"number","text":"42\n"},{"text":"}"}]],"raw":["{\"page\":\"front\",\"seconds\":42}"]}}}""";
    private const string SampleOffer = """{"req_headers":["accept: application/json"],"resp_headers":["content-type: application/json","x-cache: HIT"],"resp_body":"{\"item\":7,\"price\":20}","parsed":{"req_headers":[{"name":"Accept","value":"application/json"}],"resp_headers":[{"name":"Content-Type","value":"application/json"},{"name":"X-Cache","value":"HIT"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"price\""},{"text":": "},{"kind":"number","text":"20\n"},{"text":"}"}]],"raw":["{\"item\":7,\"price\":20}"]}}}""";
    private const string SampleWaiting = """{"req_headers":["content-type: application/json"],"req_body":"{\"item\":7,\"count\":1}","parsed":{"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"count\""},{"text":": "},{"kind":"number","text":"1\n"},{"text":"}"}]],"raw":["{\"item\":7,\"count\":1}"]}}}""";
    private const string SamplePicture = """{"req_headers":["accept: image/*"],"resp_headers":["content-type: image/png"],"parsed":{"req_headers":[{"name":"Accept","value":"image/*"}],"resp_headers":[{"name":"Content-Type","value":"image/png"}],"resp_body":{"kind":"image","format":"PNG","data":"iVBORw0KGgoAAAANSUhEUgAAAEAAAABAAgMAAADXB5lNAAAADFBMVEUAAAAufTKBx4T///+bL6pVAAAAAXRSTlMAQObYZgAAAXtJREFUeNp0lCFy60AMhpXM5IE8HNIbNKS8oMkRAvwHBBX7PuYlnrF/gxzBOY9RsIHV2ZVsx97pgszkm9W32pVk+WPtgMvq/5IAALDa8LoFWG7xDfOWAwAAQLaKGGM2mNZ5qRglk2KUAEvJi8IkrriydImDnLUDd5IszHrwCLI0AADAjYwxE8gn4Key0Z7x3I0rWh2C9eyn3qiqXQlcRtCoal/PIL+r6sAZsJ3Auzl14F1ZIJOjKzo2wZrJsTAFybavAygB8D6Q4SeAOqbVk2yURSafjGl1BspMvlggb5S14UxOtOjCAis5ddHPeNYQQNDFa4RsAhhoKcV8u0o+lJZ0BH0l/7VjO3C84o/s1V/CbvCUfetvZdan7MPTsPSX1adsG7XnNclDtlQrAOKtHyJstasxlktEaFX1aojI0eoOALhWIvJGEuMK4J9VGQCAbxHZzQrgIiKbfFJ4567bMm3cpLWT5k/GIx2gZMSSIUzHNBnkdNSTj8HL+h0AAS9v7U8slUAAAAAASUVORK5CYII=","raw":["00000000  89 50 4e 47 0d 0a 1a 0a  00 00 00 0d 49 48 44 52  |.PNG........IHDR|\n00000010  00 00 00 40 00 00 00 40  02 03 00 00 00 d7 07 99  |...@...@........|\n00000020  4d 00 00 00 0c 50 4c 54  45 00 00 00 2e 7d 32 81  |M....PLTE....}2.|\n00000030  c7 84 ff ff ff 9b 2f aa  55 00 00 00 01 74 52 4e  |....../.U....tRN|\n00000040  53 00 40 e6 d8 66 00 00  01 7b 49 44 41 54 78 da  |S.@..f...{IDATx.|\n00000050  74 94 21 72 eb 40 0c 86  95 cc e4 81 3c 1c d2 1b  |t.!r.@......<...|\n"]}}}""";
}
