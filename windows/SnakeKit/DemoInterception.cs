namespace SnakeKit;

/// Sample answers about HTTPS interception.
public sealed partial class DemoHelper
{
    private bool askedAgain, keepsContent, cleared, seen;
    private int authorities;
    private List<string> pausedSites = [];
    private string? held; // the sample request that waits
    private bool sentAgain;
    private int changes;

    private static Interception SampleInterception() => new()
    {
        On = true,
        Rules =
        [
            new ContentRule { Name = "No ads", Sites = ["news.example/api"], Pattern = "\"ads\":true", Action = ContentRule.Replace, Replacement = "\"ads\":false" },
            new ContentRule { Name = "No tracking", Direction = ContentRule.Upload, Where = ContentRule.Url, Pattern = "/track?", Action = ContentRule.Block },
        ],
    };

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

    /// Not as fine as the helper, which looks at what each policy can take.
    public Task<MovedSites> MoveSitesAsync(string name, CancellationToken ct = default)
    {
        var list = cfg.Mitm?.Entries.ToList() ?? [];
        foreach (var p in cfg.Policies) p.Mitm = [.. list.Except(p.Mitm), .. p.Mitm];
        var moved = new MovedSites { Policies = [.. cfg.Policies.Select(p => p.Name)], Added = name };
        cfg.Policies.Add(new Policy { Id = cfg.NextPolicyId(), Name = name, Kind = PolicyKind.Direct, Mitm = list });
        cfg.Intercept(m => (m.Domains, m.SiteRules) = ([], []));
        return Task.FromResult(moved);
    }

    // The marks of JSON are among those that values of lines have.
    private static readonly System.Text.Json.JsonSerializerOptions Plain = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    // Only the site, status and body.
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

    // Without the switch only what a rule recorded is there.
    private long LiveSeq => (seen ? 4 : 3) + changes;

    public Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default) => Task.FromResult(new LiveTraffic
    {
        Seq = LiveSeq, Content = keepsContent, Hold = pausedSites,
        Events = cleared || after == LiveSeq ? [] : [.. (seen ? held is null ? [1L, 2, 3] : [1L, 2, 3, 4] : new[] { 1L, 3 }).Concat(seen && sentAgain ? [5L] : []).Select(id => Sample(id, false))],
    });

    public Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default) => Task.FromResult(Sample(id, keepsContent));

    public Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default)
    {
        keepsContent = on;
        if (!on) pausedSites = [];
        seen |= on;
        return LiveAsync(LiveSeq, ct);
    }

    public Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default)
    {
        cleared = true;
        return LiveAsync(LiveSeq, ct);
    }

    public Task<LiveTraffic> HoldAsync(List<string> sites, CancellationToken ct = default)
    {
        pausedSites = sites;
        held = sites.Count > 0 ? "waiting" : held == "waiting" ? "sent" : held;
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

    public Task SendAgainAsync(RequestDraft draft, CancellationToken ct = default)
    {
        sentAgain = true;
        changes++;
        return Task.CompletedTask;
    }

    public Task<RequestDraft> RequestDraftAsync(long id, CancellationToken ct = default) => Task.FromResult(id == 4
        ? new RequestDraft { Method = "POST", Url = "https://example.com/cart", Headers = ["content-type: application/json", "cookie: session=7f3a"], Body = "{\"item\":7,\"count\":1}", From = id }
        : new RequestDraft { Method = "GET", Url = "https://news.example/api/front?page=1&lang=en", Headers = ["accept: application/json", "cookie: session=7f3a; theme=dark"], From = id });

    public Task<CurlCommand> CurlAsync(long id, CancellationToken ct = default) =>
        Task.FromResult(new CurlCommand { Text = "curl --globoff --url \"https://news.example/api/front?page=1^&lang=en\" -H \"accept: application/json\"" });

    public Task<string> HarAsync(long? id, bool logins, CancellationToken ct = default) =>
        Task.FromResult("""{"log":{"version":"1.2","creator":{"name":"Snake","version":"demo"},"entries":[]}}""");

    private Exchange Sample(long id, bool content)
    {
        var e = new Exchange { Id = id, Conn = id == 3 ? 2 : 1, Time = DateTimeOffset.Now, App = new AppInfo { Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, Method = "GET", Host = "example.com", Path = "/", Done = true };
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
                (e.Method, e.Path, e.Held, e.Done, e.Status) = ("POST", "/cart", held, held != "waiting", held is "waiting" or "stopped" ? null : 200);
                break;
            case 5:
                (e.Host, e.Path, e.Status, e.Received, e.Again) = ("news.example", "/api/front?page=1&lang=en", 200, 95, true);
                break;
            default:
                (e.Method, e.Path, e.Blocked) = ("POST", "/track?id=7", ContentRule.Upload);
                e.Matches = [new() { Rule = "No tracking", Count = 1 }];
                break;
        }
        if (content)
        {
            var more = Json.Read<Exchange>(id switch { 1 or 5 => SampleNews, 2 => SamplePicture, 4 => SampleWaiting, _ => SampleBlocked });
            (e.RequestHeaders, e.RequestBody, e.AnswerHeaders, e.AnswerBody, e.Parsed) = (more.RequestHeaders, more.RequestBody, more.AnswerHeaders, more.AnswerBody, more.Parsed);
        }
        return e;
    }

    // Two answers as the helper gives them.
    private const string SampleNews = """{"req_headers":["accept: application/json","cookie: session=7f3a; theme=dark"],"resp_headers":["cache-control: private, max-age=60","content-type: application/json"],"resp_body":"{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}","parsed":{"query":[{"name":"page","value":"1"},{"name":"lang","value":"en"}],"req_headers":[{"name":"Accept","value":"application/json"},{"name":"Cookie","value":"session=7f3a; theme=dark","parts":[{"name":"session","value":"7f3a"},{"name":"theme","value":"dark"}]}],"resp_headers":[{"name":"Cache-Control","value":"private, max-age=60","parts":[{"name":"private"},{"name":"max-age","value":"60"}]},{"name":"Content-Type","value":"application/json"}],"resp_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"title\""},{"text":": "},{"kind":"string","text":"\"Hello\""},{"text":",\n  "},{"kind":"key","text":"\"ads\""},{"text":": "},{"kind":"word","text":"false"},{"text":",\n  "},{"kind":"key","text":"\"stories\""},{"text":": [\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"1"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"number","text":"4.5"},{"text":",\n      "},{"kind":"key","text":"\"by\""},{"text":": "},{"kind":"string","text":"\"Ada\"\n    "},{"text":"},\n    {\n      "},{"kind":"key","text":"\"id\""},{"text":": "},{"kind":"number","text":"2"},{"text":",\n      "},{"kind":"key","text":"\"score\""},{"text":": "},{"kind":"word","text":"null\n    "},{"text":"}\n  ]\n}"}]],"raw":["{\"title\":\"Hello\",\"ads\":false,\"stories\":[{\"id\":1,\"score\":4.5,\"by\":\"Ada\"},{\"id\":2,\"score\":null}]}"]}}}""";
    private const string SampleBlocked = """{"req_headers":["content-type: application/json"],"req_body":"{\"page\":\"front\",\"seconds\":42}","parsed":{"query":[{"name":"id","value":"7"}],"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"page\""},{"text":": "},{"kind":"string","text":"\"front\""},{"text":",\n  "},{"kind":"key","text":"\"seconds\""},{"text":": "},{"kind":"number","text":"42\n"},{"text":"}"}]],"raw":["{\"page\":\"front\",\"seconds\":42}"]}}}""";
    private const string SampleWaiting = """{"req_headers":["content-type: application/json"],"req_body":"{\"item\":7,\"count\":1}","parsed":{"req_headers":[{"name":"Content-Type","value":"application/json"}],"req_body":{"kind":"text","format":"JSON","blocks":[[{"text":"{\n  "},{"kind":"key","text":"\"item\""},{"text":": "},{"kind":"number","text":"7"},{"text":",\n  "},{"kind":"key","text":"\"count\""},{"text":": "},{"kind":"number","text":"1\n"},{"text":"}"}]],"raw":["{\"item\":7,\"count\":1}"]}}}""";
    private const string SamplePicture = """{"req_headers":["accept: image/*"],"resp_headers":["content-type: image/png"],"parsed":{"req_headers":[{"name":"Accept","value":"image/*"}],"resp_headers":[{"name":"Content-Type","value":"image/png"}],"resp_body":{"kind":"image","format":"PNG","data":"iVBORw0KGgoAAAANSUhEUgAAAEAAAABAAgMAAADXB5lNAAAADFBMVEUAAAAufTKBx4T///+bL6pVAAAAAXRSTlMAQObYZgAAAXtJREFUeNp0lCFy60AMhpXM5IE8HNIbNKS8oMkRAvwHBBX7PuYlnrF/gxzBOY9RsIHV2ZVsx97pgszkm9W32pVk+WPtgMvq/5IAALDa8LoFWG7xDfOWAwAAQLaKGGM2mNZ5qRglk2KUAEvJi8IkrriydImDnLUDd5IszHrwCLI0AADAjYwxE8gn4Key0Z7x3I0rWh2C9eyn3qiqXQlcRtCoal/PIL+r6sAZsJ3Auzl14F1ZIJOjKzo2wZrJsTAFybavAygB8D6Q4SeAOqbVk2yURSafjGl1BspMvlggb5S14UxOtOjCAis5ddHPeNYQQNDFa4RsAhhoKcV8u0o+lJZ0BH0l/7VjO3C84o/s1V/CbvCUfetvZdan7MPTsPSX1adsG7XnNclDtlQrAOKtHyJstasxlktEaFX1aojI0eoOALhWIvJGEuMK4J9VGQCAbxHZzQrgIiKbfFJ4567bMm3cpLWT5k/GIx2gZMSSIUzHNBnkdNSTj8HL+h0AAS9v7U8slUAAAAAASUVORK5CYII=","raw":["00000000  89 50 4e 47 0d 0a 1a 0a  00 00 00 0d 49 48 44 52  |.PNG........IHDR|\n00000010  00 00 00 40 00 00 00 40  02 03 00 00 00 d7 07 99  |...@...@........|\n00000020  4d 00 00 00 0c 50 4c 54  45 00 00 00 2e 7d 32 81  |M....PLTE....}2.|\n00000030  c7 84 ff ff ff 9b 2f aa  55 00 00 00 01 74 52 4e  |....../.U....tRN|\n00000040  53 00 40 e6 d8 66 00 00  01 7b 49 44 41 54 78 da  |S.@..f...{IDATx.|\n00000050  74 94 21 72 eb 40 0c 86  95 cc e4 81 3c 1c d2 1b  |t.!r.@......<...|\n"]}}}""";
}
