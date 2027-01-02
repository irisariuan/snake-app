using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json.Nodes;
using Xunit;

namespace SnakeKit.Tests;

public class InterceptionTests
{
    [Fact]
    public void SettingsKeepWhatTheyDoNotKnow()
    {
        const string text = """{"on":true,"open_ech":true,"later":{"a":1}}""";
        var c = Json.Read<ClientConfig>("{\"mitm\":" + text + "}");
        Assert.Null(c.Extra);
        Assert.True(c.Mitm!.OpenEch);
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(text), JsonNode.Parse(Json.Write(c))!["mitm"]));
        // Not kept once the person emptied them.
        var empty = new ClientConfig();
        empty.Intercept(m => m.On = true);
        Assert.NotNull(empty.Mitm);
        empty.Intercept(m => m.On = null);
        Assert.Null(empty.Mitm);
    }

    [Fact]
    public void KeptBodies()
    {
        var m = new Interception { On = true };
        Assert.Equal(6, m.KeptChoices.Count);
        m.KeepBodies = 5 << 20;
        Assert.Equal(5 << 20, m.KeptChoices[^1].Value);
        // Back to the start only: the helper has to be told, and answers without it.
        m.KeepBodies = 0;
        m.OnlyWatched = false;
        m.AcceptIncoming = false;
        Assert.Contains("\"only_watched\":false", Json.Write(m));
        Assert.Contains("\"accept_incoming\":false", Json.Write(m));
        Assert.Contains("\"keep_bodies\":0", Json.Write(m));
        Assert.True(new ClientConfig { Mitm = new Interception { On = true } }.Holds(new ClientConfig { Mitm = m }));
    }

    [Theory]
    [InlineData("/a/movie.mp4?x=/y.exe", "", false, "movie.mp4")]
    [InlineData("/a/list", "application/json; charset=utf-8", false, "list.json")]
    [InlineData("/", "image/png", false, "answer.png")]
    [InlineData("/up.php", "text/plain", true, "request.txt")]
    [InlineData("/a:b\\c", "", false, "a_b_c.bin")]
    public void FileNames(string path, string type, bool sent, string name)
    {
        List<string> headers = ["Content-Type: " + type];
        Assert.Equal(name, new Exchange { Path = path, RequestHeaders = headers, AnswerHeaders = headers }.FileName(sent));
    }

    [Fact]
    public void RulesOfAPolicy()
    {
        var p = new Policy { Id = 1, Name = "P" };
        // Sent also when it is empty: without the field the helper keeps the rules.
        Assert.Contains("\"mitm\":[]", Json.Write(p));
        p.SetSites("  a.example \r\r# why\ndrop:b.example/ads\r\ndrop:b.example/ads");
        Assert.Equal(["a.example", "# why", "drop:b.example/ads", "drop:b.example/ads"], p.Mitm);
        Assert.True(p.HasSites() && p.TakesNothing());
        // From elsewhere they wait until they are agreed to.
        p.MitmHeld = true;
        Assert.True(p.Copy().MitmHeld);
        p.SetSites(string.Join("\r", p.Mitm));
        Assert.True(p.MitmHeld);
        var was = p.Copy();
        p.SetSites("a.example");
        Assert.True(p.MitmHeld);
        p.SetSites("");
        Assert.Null(p.MitmHeld);
        p.SetSites("a.example");
        // What a yes also allows.
        var led = new ClientConfig { RuleLists = [new() { Name = "L", Domains = ["Redirect [mode=connect]:a.example;to:b.example", "redirector.example"] }] };
        Assert.Equal(["Redirect [mode=connect]:a.example;to:b.example"], led.Redirects(new Policy { Lists = ["L", "gone"] }));
        Assert.Empty(led.Redirects(p));
        Assert.False(new Policy { Mitm = ["# why"] }.HasSites());
        Assert.False(new Policy { Lists = ["L"] }.TakesNothing());
        // They are this computer's, also of a router's policy.
        Assert.True(p.SameOnRouter(was));
        var c = new ClientConfig { Policies = [was] };
        c.SaveOwn(p, was, [], []);
        Assert.Equal(["a.example"], c.Policies[0].Mitm);
    }

    [Fact]
    public void InterceptionRulesWithoutTheHelper()
    {
        var r = RulesText.Local("app:x\nreplace:a.example;text:old text;to:new\na b", RulesText.ModeIntercept, null);
        Assert.Equal(["site", "site", "site"], r.Lines.Select(l => l.Kind));
        Assert.Equal(1, r.Errors);
        Assert.Equal(["drop:"], RulesText.Local("dr", RulesText.ModeIntercept, 2).Completion!.Items.Select(i => i.Text));
        Assert.Equal(["slow:"], RulesText.Local("sl", RulesText.ModeIntercept, 2).Completion!.Items.Select(i => i.Text));
    }

    [Fact]
    public async Task OpenedByItself()
    {
        // Sent also when it is off: without the field the helper keeps it.
        Assert.Contains("\"mitm_auto\":false", Json.Write(new ClientConfig().NewPolicy()));
        var p = new ClientConfig().NewPolicy(true);
        Assert.True(p.Copy().MitmAuto && p.HasMitm());
        p.MitmHeld = true;
        p.SetSites("");
        var led = p.Copy();
        (led.Name, led.Domains) = ("Led", ["redirect:a.example;to:b.example"]);
        // They wait only where a rule leads a site.
        Assert.Equal(["Led"], new ClientConfig { Policies = [p, led] }.PoliciesWaiting().Select(p => p.Name));
        // It is this computer's, also of a router's policy.
        var was = p.Copy();
        (was.MitmAuto, was.MitmHeld) = (false, null);
        Assert.True(p.SameOnRouter(was) && !p.SameSites(was));
        var c = new ClientConfig { Policies = [was] };
        c.SaveOwn(p, was, [], []);
        Assert.True(c.Policies[0].MitmAuto && c.Policies[0].MitmHeld == true);

        NeededSite S(string site, string state, string rule = "r") => new() { Rule = rule, Site = site, State = state };
        var shown = NeededSite.Shown([S("a", "auto"), S("b", "needed"), S("a", "auto", "other"), S("", "later")]);
        Assert.Equal(["b", "r", "a"], shown.Select(s => s.Title));
        Assert.Equal("later", shown[1].Detail);
        var demo = new DemoHelper();
        led.MitmHeld = null;
        Assert.Equal("auto", (await demo.NeededSitesAsync(led)).Single().State);
    }

    [Fact]
    public void ContentRulesOfAPolicy()
    {
        ContentRule R(string pattern, bool? off = null) => new() { Pattern = pattern, Disabled = off };
        var p = new Policy { Id = 1, Name = "P", Content = [R("a"), R("b")], MitmHeld = true };
        // Sent also when there are none: without the field the helper keeps them.
        Assert.Contains("\"content\":[]", Json.Write(new Policy()));
        // They wait together with the lines.
        p.SetSites("");
        Assert.True(p.HasMitm() && p.MitmHeld == true && !p.HasSites());
        // They are this computer's, also of a router's policy.
        var was = p.Copy();
        Assert.True(was.SameSites(p));
        p.Content[0] = R("a", true);
        Assert.True(!was.SameSites(p) && p.SameOnRouter(was));
        var c = new ClientConfig { Policies = [was] };
        c.SaveOwn(p, was, [], []);
        Assert.Equal([true, null], c.Policies[0].Content.Select(r => r.Disabled));
        c.PutFollowed(new Policy { Id = 1, Name = "Q" });
        Assert.Equal(2, c.Policies[0].Content.Count);
    }

    [Fact]
    public void RuleTakesWhatWasTyped()
    {
        var r = new ContentRule { Where = ContentRule.Url, Replacement = "left", Regex = false };
        Assert.NotNull(r.Take("", "", ""));
        r.Pattern = " p ";
        Assert.NotNull(r.Take("", "", "app:name:a\r\n!app:name:b".Replace("\r\n", "\n")));
        Assert.Null(r.Take(" x ", " a.example/shop \r\r", "app:name:a\n# why\napp[tag=x]:name:b\napp:name:a"));
        Assert.Equal(("x", ContentRule.Body, " p ", null, null), (r.Name, r.Where, r.Pattern, r.Replacement, r.Regex));
        Assert.Equal(["a.example/shop"], r.Sites);
        Assert.Equal("app:name:a\napp[tag=x]:name:b", r.AppsText);
    }

    [Fact]
    public void LiveTrafficAdds()
    {
        static Exchange E(long id, int? status = null) => new() { Id = id, Status = status };
        var l = new LiveTraffic();
        Assert.True(l.Add(new() { Events = [E(1), E(2)], Seq = 2, Content = true }, 0));
        // The first one got its answer.
        Assert.True(l.Add(new() { Events = [E(1, 200), E(3)], Seq = 4, Content = true }, 2));
        Assert.Equal([1, 2, 3], l.Events.Select(e => e.Id));
        Assert.Equal("200", l.Events[0].Outcome);
        Assert.True(l.Content);
        // An answer to an older question, and nothing new.
        Assert.False(l.Add(new() { Events = [E(9)], Seq = 9 }, 2));
        Assert.False(l.Add(new() { Seq = 4, Content = true }, 4));
        // The helper started again.
        Assert.True(l.Add(new() { Events = [E(1)], Seq = 1, Content = true }, 4));
        Assert.Single(l.Events);
        l.Add(new() { Events = [.. Enumerable.Range(1, 300).Select(n => E(n))], Seq = 300, Content = true }, 1);
        Assert.Equal((LiveTraffic.Most, 101), (l.Events.Count, l.Events[0].Id));
        // A WebSocket that goes on stays, but the list is not only for those.
        List<Exchange> Sockets(int open)
        {
            var many = Enumerable.Range(1, 300).Select(n => E(n)).ToList();
            foreach (var e in many) (e.WebSocket, e.Stream) = (e.Id <= open && e.Id % 2 == 1, e.Id <= open && e.Id % 2 == 0);
            var with = new LiveTraffic();
            with.Add(new() { Events = many, Seq = 300, Content = true }, 0);
            return with.Events;
        }
        Assert.Equal((200, 1L, 102L), (Sockets(1).Count, Sockets(1)[0].Id, Sockets(1)[1].Id));
        Assert.Equal((200, 100), (Sockets(150).Count, Sockets(150).Count(e => e.StaysOpen)));
        // Why contents are missing is only said where it holds.
        Assert.Empty(new Exchange { Done = true, RequestHeaders = ["a: b"] }.Missing);
        Assert.Single(new Exchange { Done = true, RequestHeaders = ["a: b"], Blocked = "upload" }.Missing);
        Assert.Equal(2, new Exchange { Done = true, Blocked = "upload" }.Missing.Count);
        // Switched off they stay, but not what the browser told. An older helper keeps only what a rule was for.
        l.Events[0].Browser = new();
        l.Switched(false, true);
        Assert.Equal((LiveTraffic.Most - 1, 102L), (l.Events.Count, l.Events[0].Id));
        l.Events[5].Matches = [new() { Rule = "r", Count = 1 }];
        l.Switched(false, false);
        Assert.Equal(107, Assert.Single(l.Events).Id);
    }

    [Fact]
    public async Task PausedAnswers()
    {
        var on = Json.Read<LiveTraffic>("""{"events":[{"id":1,"host":"a.example","status":200,"held":"sent","held_answer":"waiting"}],"seq":2,"content":true,"hold":["a.example"],"hold_what":"both"}""");
        Assert.True(on.Events[0].AnswerWaits);
        Assert.Equal(("Paused", "1 answer waits for you."), (on.Events[0].Outcome, on.WaitingText));
        on.Events.Add(new Exchange { Id = 2, Held = "waiting" });
        Assert.Equal("2 requests and answers wait for you.", on.WaitingText);
        on.Events = [];
        Assert.Equal("Requests to a.example and their answers are paused.", on.WaitingText);
        // Only what waits changed.
        Assert.True(on.Add(new() { Seq = 2, Content = true, Hold = ["a.example"], HoldWhat = LiveTraffic.Answers }, 2));
        Assert.Equal("Answers of a.example are paused.", on.WaitingText);
        on.Switched(false, true);
        Assert.Equal(LiveTraffic.Requests, on.HoldWhat);
        Assert.Equal("Stopped", new Exchange { HeldAnswer = "stopped", Blocked = "download", Done = true }.Outcome);

        var a = new AnswerDraft { Status = 200, Body = "a\r\nb" };
        Assert.Null(a.Typed("abc", "", ""));
        var t = a.Typed(" 404 ", "A: 1\r\rB: 2", "a\rb")!;
        Assert.Equal((404, "a\r\nb", 2), (t.Status, t.Body, t.Headers.Count));

        var demo = new DemoHelper();
        await demo.KeepContentAsync(true);
        await demo.HoldAsync(["example.com"], LiveTraffic.Answers);
        Assert.True((await demo.ExchangeAsync(7)).AnswerWaits);
        await demo.PassOnAsync(7, new HeldReply { Answer = await demo.AnswerDraftAsync(7) });
        Assert.EndsWith("changed by you", (await demo.ExchangeAsync(7)).Detail);
        await Assert.ThrowsAsync<HelperException>(() => demo.PassOnAsync(7, new HeldReply()));
    }

    [Fact]
    public async Task Streams()
    {
        var e = Json.Read<Exchange>("""{"id":1,"time":"2026-12-24T10:00:00Z","status":200,"received":73,"stream":true}""");
        Assert.Equal(("200 \u00b7 Streaming", $"200 \u00b7 Streaming \u00b7 {Exchange.Size(73)}"), (e.Progress, e.Detail));
        e.Done = true;
        Assert.Equal(("200", $"200 \u00b7 Streamed \u00b7 {Exchange.Size(73)}"), (e.Progress, e.Detail));
        // The app did not get it yet, or at all.
        Assert.DoesNotContain("Stream", new Exchange { Status = 200, Stream = true, HeldAnswer = "waiting" }.Detail);
        Assert.DoesNotContain("Stream", new Exchange { Status = 200, Stream = true, HeldAnswer = "stopped", Done = true }.Detail);
        var demo = new DemoHelper();
        await demo.KeepContentAsync(true);
        Assert.Equal("SSE", (await demo.ExchangeAsync(8)).Parsed?.AnswerBody?.Format);
    }

    [Fact]
    public void ProtobufDrafts()
    {
        const string note = "This is Protobuf, written with the numbers of its fields. Snake turns it back into bytes.";
        var d = Json.Read<RequestDraft>("""{"method":"POST","url":"u","headers":[],"body":"1: 5\n","body_format":"protobuf","from":7}""");
        Assert.Equal(note, d.BodyNote);
        Assert.Contains("\"body_format\":\"protobuf\"", Json.Write(d.Typed("POST", "u", "", "1: 6\r")));
        var a = Json.Read<AnswerDraft>("""{"status":200,"headers":[],"body":"1: 5\n","body_format":"protobuf"}""");
        Assert.Equal(note, a.BodyNote);
        Assert.Contains("\"body_format\":\"protobuf\"", Json.Write(a.Typed("200", "", "1: 6\r")!));
        // Of an older helper, and of a newer one.
        var plain = Json.Read<RequestDraft>("""{"method":"GET","url":"u","headers":[],"body":"","from":7}""");
        Assert.Null(plain.BodyNote);
        Assert.DoesNotContain("body_format", Json.Write(plain.Typed("GET", "u", "", "")));
        var plainAnswer = Json.Read<AnswerDraft>("""{"status":200,"headers":[],"body":""}""");
        Assert.Null(plainAnswer.BodyNote);
        Assert.DoesNotContain("body_format", Json.Write(plainAnswer));
        var newer = Json.Read<AnswerDraft>("""{"status":200,"headers":[],"body":"","body_format":"new"}""");
        Assert.Null(newer.BodyNote);
        Assert.Contains("\"body_format\":\"new\"", Json.Write(newer));
        var held = new AnswerDraft { BodyState = "fixed" }.BodyNote;
        Assert.True(held is not null && held != note);
    }

    [Fact]
    public async Task PausedRequests()
    {
        var on = Json.Read<LiveTraffic>("""{"events":[{"id":1,"host":"a.example","held":"waiting"}],"seq":2,"content":true,"hold":["a.example"]}""");
        Assert.Equal(("Paused", 1), (on.Events[0].Outcome, on.Waiting));
        // Only the sites changed.
        Assert.True(on.Add(new() { Seq = 2, Content = true }, 2));
        Assert.Empty(on.Hold);
        on.Hold = ["b.example"];
        on.Switched(false, true);
        Assert.Empty(on.Hold);
        Assert.Equal("Stopped", new Exchange { Held = "stopped", Blocked = "upload", Done = true }.Outcome);
        Assert.Equal("200 \u00b7 sent by you \u00b7 changed by you", new Exchange { Status = 200, Again = true, Held = "changed", Edited = true }.Detail);
        Assert.Equal(["a.example", "*.b.example"], LiveTraffic.Sites(" a.example, *.b.example\r"));

        var d = new RequestDraft { Method = "POST", Url = "u", Body = "a\r\nb\n", BodyState = "cut", From = 7 };
        var t = d.Typed("PUT", "v", "A: 1\r\rB: 2\r", "a\rb\r");
        Assert.Equal(("PUT", "v", "a\r\nb\n", "cut", 7), (t.Method, t.Url, t.Body, t.BodyState, t.From));
        Assert.Equal(["A: 1", "B: 2"], t.Headers);
        Assert.Equal("a\r\nc", d.Typed("", "", "", "a\rc").Body);
        Assert.NotNull(t.BodyNote);

        var demo = new DemoHelper();
        await demo.KeepContentAsync(true);
        await demo.HoldAsync(["example.com"]);
        Assert.True((await demo.ExchangeAsync(5)).IsWaiting);
        await demo.LetGoAsync(5, new HeldAnswer { Stop = true });
        Assert.Equal("Stopped", (await demo.ExchangeAsync(5)).Outcome);
        await Assert.ThrowsAsync<HelperException>(() => demo.LetGoAsync(5, new HeldAnswer()));
    }

    /// Requests are rows of the Activity list, by time; one from before every connection comes last.
    [Fact]
    public async Task RequestsInActivity()
    {
        var demo = new DemoHelper();
        Assert.Equal([1, 2, 3, 4, 8], (await demo.LiveAsync(0)).Events.Select(e => e.Id));
        await demo.KeepContentAsync(true);
        var requests = (await demo.LiveAsync(0)).Events;
        var records = await demo.RecordsAsync();
        var rows = Enumerable.Reverse(records.Zip(FlowRecord.RowKeys(records))).ToList();
        Assert.Equal("news.example", Assert.Single(records, r => r.Conn == requests[0].Conn).Name);
        for (var i = 0; i < 5; i++) requests[i].Time = i == 0 ? rows[^1].First.Time.AddSeconds(-5) : rows[0].First.Time.AddSeconds(5);
        Assert.Equal(["request|8", "request|4", "request|3", "request|2", .. rows.Select(r => r.Second), "request|1"], LiveTraffic.Among(rows, requests).Select(x => x.Key));
    }

    [Fact]
    public async Task ReadsMessages()
    {
        var e = Json.Read<Exchange>("""{"id":1,"time":"2026-12-24T10:00:00Z","status":101,"websocket":true,"msgs_sent":1,"msgs_received":2,"messages":[{"n":7,"time":"2026-12-24T10:00:00Z","sent":true,"kind":"text","size":17,"text":"a\u202eb","blocked":true},{"n":8,"time":"2026-12-24T10:00:00Z","kind":"binary","size":3},{"n":9,"time":"2026-12-24T10:00:00Z","kind":"close","size":5,"code":1000,"text":"bye"}]}""");
        Assert.Equal("Connected \u00b7 3 messages", e.Detail);
        Assert.Equal(["a\\u{202e}b", "Binary data", "Closed the connection \u00b7 1000 \u00b7 bye"], e.Messages.Select(m => m.Line));
        Assert.Equal([true, true, false], e.Messages.Select(m => m.Opens));
        Assert.EndsWith("\u00b7 Blocked", e.Messages[0].Detail);
        var demo = new DemoHelper();
        await demo.KeepContentAsync(true);
        Assert.Equal(4, (await demo.ExchangeAsync(4)).Messages.Count);
        Assert.Equal("JSON", (await demo.MessageAsync(4, 1)).Parsed?.Format);
    }

    [Fact]
    public void ReadsTheHelper()
    {
        var s = Json.Read<InterceptionStatus>("""{"on":true,"ca":{"subject":"Snake CA","fingerprint":"AB","not_after":"2036-11-28T10:00:00Z"},"list":[{"app":{"path":"C:\\a\\b.exe"},"name":"a.example","until":"2026-12-24T10:00:00Z","reason":"why"}]}""");
        Assert.Equal("b.exe", s.List[0].App.DisplayName);
        Assert.Empty(Json.Read<InterceptionStatus>("""{"on":false,"list":null}""").List);
        var e = Json.Read<Exchange>("""{"id":3,"time":"2026-12-24T10:00:00.5+01:00","app":{"path":"C:\\a\\b.exe"},"host":"a.example","method":"GET","path":"/","status":200,"received":2048,"done":true,"edited":true,"matches":[{"rule":"r","action":"replace","count":2}]}""");
        Assert.Equal("200 \u00b7 2 KB \u00b7 changed by a rule", e.Detail);
        Assert.Equal("https://a.example/", e.Address);
        Assert.Equal("http://a.example/", Json.Read<Exchange>("""{"id":3,"scheme":"http","host":"a.example","path":"/"}""").Address);
        e.Blocked = "upload";
        Assert.Equal("Blocked", e.Outcome);
    }

    [Fact]
    public async Task ReadsWhatToDraw()
    {
        var demo = new DemoHelper();
        await demo.KeepContentAsync(true);
        var news = (await demo.ExchangeAsync(1)).Parsed!;
        Assert.Equal(["page", "lang"], news.Query.Select(f => f.Name));
        Assert.Equal(["7f3a", "dark"], news.RequestHeaders[1].Parts.Select(f => f.Value));
        Assert.Null(news.RequestBody);
        var body = news.AnswerBody!;
        Assert.Equal((ParsedExchange.Body.Text, "JSON", "key"), (body.Kind, body.Format, body.Blocks[0][1].Kind));
        Assert.NotNull(body.Blocks[0][1].Colour(true));
        Assert.Null(new ParsedExchange.Run { Kind = "new" }.Colour(true));
        var logo = (await demo.ExchangeAsync(2)).Parsed!.AnswerBody!;
        Assert.Equal((ParsedExchange.Body.Image, 473, 1), (logo.Kind, logo.Data.Length, logo.Raw.Count));
        Assert.Null(Json.Read<Exchange>("""{"id":1,"resp_body":"x"}""").Parsed);
        // Parsed or raw is a choice only for what was kept.
        static bool Raw(string rest) => Json.Read<Exchange>("{\"id\":1,\"done\":true," + rest + "}").HasRaw;
        Assert.False(Raw("""
            "parsed":{"query":[{"name":"q","value":"1"}]}
            """));
        Assert.False(Raw("""
            "parsed":{"resp_body":{"kind":"left_out"}}
            """));
        Assert.False(Raw("""
            "resp_headers":["a: b"]
            """));
        Assert.True(Raw("""
            "resp_headers":["a: b"],"parsed":{"resp_body":{"kind":"left_out"}}
            """));
        Assert.True(Raw("""
            "parsed":{"resp_body":{"kind":"text","raw":["x"]}}
            """));
        Assert.True(Raw("""
            "messages":[{"n":1,"time":"2026-12-24T10:00:00Z","kind":"text","size":5}],"parsed":{}
            """));
        Assert.Equal(("a\n", "a"), (ParsedExchange.WithoutLastBreak("a\n\n"), ParsedExchange.WithoutLastBreak("a")));
    }

    [Fact]
    public void AuthorityNobodyTrusts()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var ask = new CertificateRequest("CN=Snake CA test", key, HashAlgorithmName.SHA256);
        ask.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, false, 0, true));
        using var root = ask.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1), DateTimeOffset.Now.AddDays(1));
        using var leafKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        using var leaf = new CertificateRequest("CN=snake-check.invalid", leafKey, HashAlgorithmName.SHA256).Create(root, DateTimeOffset.Now.AddHours(-1), DateTimeOffset.Now.AddHours(1), [1, 2, 3]);
        var a = Json.Read<Authority>(Json.Write(new { info = new { subject = "s" }, der = root.Export(X509ContentType.Cert), probe = leaf.Export(X509ContentType.Cert) }));
        Assert.False(a.IsTrusted());
    }

    [Fact]
    public void LinesOfFakes()
    {
        const string text = "a.example\n fake:b.example;body:x \nFAKE[status=404]:c.example\n!fake.example\nfake.example\n\n";
        var all = FakeLines.All(text);
        Assert.Equal([new(1, "fake:b.example;body:x"), new(2, "FAKE[status=404]:c.example")], all);
        Assert.Equal("new", FakeLines.Putting("new", all[1], text).Split('\n')[2]);
        // The lines moved while the form was open, or the line is gone.
        Assert.Equal("new\nz.example", FakeLines.Putting("new", all[1], "FAKE[status=404]:c.example\nz.example"));
        Assert.Equal("z.example\nnew", FakeLines.Putting("new", all[0], "z.example\n\n"));
        Assert.Equal("new", FakeLines.Putting("new", null, ""));
    }

    [Fact]
    public void FormOfAFake()
    {
        const string text = """{"site":"a.example/x","methods":["GET"],"params":["id=1","x"],"req_headers":["X-A: 1"],"text":"t","part":"url","status":302,"headers":[{"name":"Location","value":"https://b.example/"}],"body":"a\nb","vars":true,"delay_ms":1500,"apps":["name:curl"],"comment":"why"}""";
        var f = Json.Read<FakeResponse>(text);
        Assert.Equal(("1.5", "Location: https://b.example/", "app:name:curl"), (f.DelayText, f.HeadersText, f.AppsText));
        Assert.Null(f.Take("302", "GET", f.HeadersText, f.DelayText, f.AppsText));
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(text), JsonNode.Parse(Json.Write(f))));
        f.Text = "";
        f.TakeBody("a\r\nb\rc");
        Assert.Null(f.Take(" 200 ", "get,  post", "X-A: 1\rX-B: 2", "0,25", ""));
        Assert.Equal(["GET", "POST"], f.Methods);
        Assert.True(f.Part is null && f.DelayMs == 250 && f.Body == "a\nb\nc" && f.Headers.Count == 2);
        Assert.Equal(["id=1", "q=a b"], Interception.Lines("id=1\r \v q=a b "));
        // A body that nobody changed keeps its new lines.
        f.Body = "a\r\nb";
        Assert.Equal("a\rb", f.BodyText);
        f.TakeBody("a\rb");
        Assert.Equal("a\r\nb", f.Body);
        foreach (var bad in new[] { "", "0", "x" }) Assert.NotNull(f.Take(bad, "", "", "", ""));
        foreach (var bad in new[] { "61", "-1", "x" }) Assert.NotNull(f.Take("200", "", "", bad, ""));
        Assert.NotNull(f.Take("200", "", "no colon", "", ""));
        Assert.Empty(Json.Read<FakeResponse>("""{"site":"a","status":200,"headers":null}""").Headers);
    }

    [Fact]
    public async Task TheSampleReadsItsFakeLines()
    {
        var demo = new DemoHelper();
        var said = await demo.WriteFakeAsync(new() { Site = "a.example/x", Status = 404, Body = "<p>\"a\\n\"\n # b;c" });
        Assert.Equal(@"fake[status=404]:a.example/x;body:""<p>\""a\\n\""\n # b;c""", said.Line);
        var f = (await demo.ReadFakeAsync(said.Line!)).Fake!;
        Assert.Equal(("a.example/x", 404, "<p>\"a\\n\"\n # b;c"), (f.Site, f.Status, f.Body));
        Assert.Contains("fake", (await demo.StatusAsync()).Features!);
    }

    [Fact]
    public void ThePoliciesThatWaitForAYes()
    {
        var c = new ClientConfig();
        c.Policies.Add(new Policy { Id = 1, Name = "Sites", Mitm = ["a.example"], MitmHeld = true });
        c.Policies.Add(new Policy { Id = 2, Name = "Rules", Content = [new ContentRule { Pattern = "x" }], MitmHeld = true });
        c.Policies.Add(new Policy { Id = 3, Name = "Only a note", Mitm = ["# why"], MitmHeld = true });
        c.Policies.Add(new Policy { Id = 4, Name = "Used", Mitm = ["a.example"] });
        Assert.Equal(["Sites", "Rules"], c.PoliciesWaiting().Select(p => p.Name));
    }

    [Fact]
    public async Task ARuleIsMadeFromARequestAndTried()
    {
        var demo = new DemoHelper();
        Assert.Equal("drop:news.example/api/front", (await demo.MakeRuleAsync(1, new RuleForm())).Line);
        var form = new RuleForm { Kind = RuleForm.Change, Whole = true, Method = "GET", Find = "ads" };
        Assert.NotNull((await demo.MakeRuleAsync(1, form)).Error);
        var line = (await demo.MakeRuleAsync(1, form with { To = "no ads" })).Line!;
        Assert.Equal("replace[in=download;method=GET]:news.example;text:ads;to:\"no ads\"", line);

        var c = new ClientConfig();
        c.Policies.Add(new Policy { Id = 1, Name = "A", Mitm = ["news.example"], MitmHeld = true });
        c.AddRule(line, 1);
        c.AddRule("x", 2); // gone meanwhile
        Assert.Equal((2, true), (c.Policies[0].Mitm.Count, c.Policies[0].MitmHeld));
        // The first fake: line that fits answers.
        Assert.Equal(["fake:b.example", "a.example"], RuleMaking.Adding("fake:b.example", ["a.example"], out _));

        var t = await demo.TryRulesAsync(1, c.Policies[0].Mitm, [new ContentRule { Pattern = "x" }]);
        Assert.Equal(["opens", "matched"], t.Lines.Select(l => l.State));
        Assert.Equal(("This would change:", "Answer body"), (t.Outcome, t.Changes[0].Title));
        Assert.Equal([(9, 4)], t.Changes[0].Lines[2].Marks);
        Assert.Equal("The request would be blocked.", (await demo.TryRulesAsync(1, ["drop:news.example"], [])).Outcome);
        await demo.KeepContentAsync(true);
        Assert.Contains((await demo.ExchangeAsync(1)).Parsed!.Changes[0].Lines, l => l.Kind == MessageChange.New);
    }

    /// The names are the helper's (snake-hiss sitelist.Make, snake-core tryrule).
    [Fact]
    public void WhatRulesWouldHaveDone()
    {
        var said = Json.Write(new RuleForm { Kind = RuleForm.Change, What = RuleForm.Field, Direction = ContentRule.Upload });
        foreach (var part in new[] { "\"do\":\"change\"", "\"what\":\"field\"", "\"in\":\"upload\"" }) Assert.Contains(part, said);
        Assert.True(new RuleForm { Kind = RuleForm.Change, What = RuleForm.Header, Find = "a" }.IsIncomplete);
        var t = Json.Read<RuleTrial>("""{"opened":true,"no_answer":true,"request":"cut","lines":[{"state":"matched","count":2},{"state":"other"},{"state":"wrong","error":"no"},{"state":"untried"}],"changes":null}""");
        Assert.Equal(("Nothing would change.", 3, "Matches 2 times"), (t.Outcome, t.Notes.Count, t.Lines[0].Words));
        Assert.True(t.Lines[0].Counts && !t.Lines[1].Counts && t.Lines[2].IsWrong);
        Assert.Equal("Snake would not open this site: no rule here lists it.", new RuleTrial().Outcome);
    }
}
