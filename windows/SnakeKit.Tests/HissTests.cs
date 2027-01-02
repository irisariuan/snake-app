using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

/// Rules in version 2 (Hiss): what the app reads by itself.
public class HissTests
{
    static readonly RecordRule Site = new("github.com", new Rule(RuleKind.Site, "github.com"));
    static readonly RecordRule Address = new("203.0.113.9", new Rule(RuleKind.Range, "203.0.113.9/32"));

    static List<string> Two(params string[] lines) => ["@rules 2", .. lines];
    static Policy P(int id, params string[] lines) => new() { Id = id, Name = "P" + id, Enabled = true, Domains = Two(lines) };
    static ClientConfig Of(params Policy[] policies) => new() { Policies = [.. policies] };
    static List<int?> Offered(ClientConfig c, RecordRule rule) => c.UsesOf(rule, [], null, null).Select(u => u.PolicyId).ToList();

    [Theory]
    [InlineData("@rules 2", true)]
    [InlineData("\r\n  @rules 2\r\nexample.com", true)]
    [InlineData("\uFEFF@rules 2", true)]
    // Nobody knows it yet: the helper says so.
    [InlineData("@rules 3", true)]
    [InlineData("", false)]
    [InlineData("example.com\n@rules 2", false)]
    [InlineData("# a note\n@rules 2", false)]
    public void TheFirstLineSaysTheVersion(string text, bool hiss) => Assert.Equal(hiss, Hiss.Is(text));

    [Fact]
    public void CountsLinesThatSaySomething()
    {
        Assert.Equal(2, Hiss.Count(Two("", "# note", "example.com", "  drop ads.example # why", "   ")));
        Assert.Equal(0, P(1, "", "# note").RuleCount());
        Assert.True(P(1, "# note").TakesNothing());
        Assert.False(P(1, "example.com").TakesNothing());
        Assert.Equal(3, new Policy { Domains = ["example.com", "!a.example.com"], Asns = [1] }.RuleCount());
    }

    [Fact]
    public void PlainLines()
    {
        Assert.Equal(["example.com", "203.0.113.0/24", "2001:db8::/32", "AS13335"], Hiss.Plain(Two(
            "example.com  # mine", "203.0.113.0/24", "2001:db8::/32", "AS13335",
            "!left.example", "ads.example -> drop", "**", "*.example.net", "$web and a.example",
            "const all = [", "listed.example", "]",
            "if app('a}') {", "  inner.example", "}",
            @"if app('C:\C #1\a.exe') {  # don't", "  inner.example", "}",
            "first.example,", "second.example", "-> drop")));
    }

    [Fact]
    public void WhatIsLeftOut()
    {
        Assert.Equal(["!a.example", "!?", "!?"], Hiss.LeftOut(Two("!a.example", "app('x') and !b.example", "!(c.example | d.example) and !e.example", "f.example", "day != 'monday' -> drop")));
    }

    [Theory]
    [InlineData("app('curl') and example.com", true)]
    [InlineData("const web = app('curl')", true)]
    [InlineData("example.com # app('curl')", false)]
    [InlineData("my-app.example", false)]
    public void NamesApps(string line, bool names) => Assert.Equal(names, Hiss.NamesApps(Two(line.Split(" #")[0])));

    [Fact]
    public void KeepsEveryLineAsItIs()
    {
        var p = new Policy { Asns = [5], Cidrs = ["10.0.0.0/8"] };
        Assert.Null(p.SetRules(@"app:C:\a.exe", "@rules 2\nif lookup {\n  a.example\n\n}\n)\n)", ["Video"]));
        Assert.Equal(Two("if lookup {", "  a.example", "", "}", ")", ")"), p.Domains);
        Assert.Empty(p.Asns);
        Assert.Empty(p.Cidrs);
        Assert.Equal([@"C:\a.exe"], p.Apps);
        Assert.Equal(["Video"], p.Lists);
        Assert.Equal("@rules 2\nif lookup {\n  a.example\n\n}\n)\n)", RulesText.Sites(p));
        // Back in version 1.
        Assert.Null(p.SetRules("", "example.com\nasn:7", []));
        Assert.Equal(["example.com"], p.Domains);
        Assert.Equal([7L], p.Asns.Select(a => (long)a));
    }

    [Fact]
    public void TextsOfABox()
    {
        Assert.True(Hiss.Same("@rules 2\r\na.example\r\n", "@rules 2\na.example"));
        Assert.False(Hiss.Same("a.example\n\n", "a.example"));
        Assert.Equal("a.example", Hiss.WithoutHeader("\n@rules 2\n\na.example\n"));
        Assert.Equal("a.example", Hiss.WithoutHeader("a.example"));
        Assert.Equal("", Hiss.WithoutHeader("@rules 2"));
    }

    [Fact]
    public void Indents()
    {
        const string text = "if a {\n  b\n\n    c";
        Assert.Equal("", Hiss.Indent(text, 3));
        Assert.Equal("  ", Hiss.Indent(text, 10));
        Assert.Equal(" ", Hiss.Indent(text, 8));
        Assert.Equal("", Hiss.Indent(text, 11));
        Assert.Equal("    ", Hiss.Indent(text, text.Length));
        Assert.Equal([0], Hiss.LineStarts(text, 0, 7));
        Assert.Equal([0, 7], Hiss.LineStarts(text, 2, 8));
        Assert.Equal([7, 11, 12], Hiss.LineStarts(text, 9, text.Length));
    }

    [Fact]
    public void RuleListsInVersion2()
    {
        var l = new RuleList { Name = "L", Asns = [3] };
        Assert.Null(l.SetText("@rules 2\n# note\na.example\n\nb.example -> drop"));
        Assert.Equal(Two("# note", "a.example", "", "b.example -> drop"), l.Domains);
        Assert.Equal(2, l.Count());
        Assert.Equal("@rules 2\n# note\na.example\n\nb.example -> drop", l.Text());
    }

    [Fact]
    public void AddsFromActivity()
    {
        Assert.Equal("203.0.113.9/32", Address.TextIn(hiss: true));
        Assert.Equal("cidr:203.0.113.9/32", Address.TextIn(hiss: false));
        Assert.Equal("github.com", Site.TextIn(hiss: true));
        // Only comments and commands, and one that leaves the site out, are not offered.
        var c = Of(P(1, "example.org"), P(2, "# note"), P(3, "ads.example -> drop"), P(4, "example.org", "!github.com"));
        Assert.Equal([1], Offered(c, Site));
        Assert.Equal([1, 4], Offered(c, Address));
        // The first already takes them.
        Assert.Empty(Offered(Of(P(1, "github.com")), Site));
        Assert.Empty(Offered(Of(P(1, "203.0.113.0/24")), Address));
    }

    [Fact]
    public void Redirects()
    {
        var c = Of(P(1, "old.example -> redirect(new.example)", "# a -> redirect(b)", "redirect.example"));
        Assert.Equal(["old.example -> redirect(new.example)"], c.Redirects(c.Policies[0]));
        c.Policies[0].Domains = ["redirect:old.example;to:new.example"];
        Assert.Single(c.Redirects(c.Policies[0]));
    }

    [Fact]
    public void ExtensionsInRules()
    {
        var c = Of(P(1, "extension(\"pick\") == \"work\" -> route"), P(2, "extension('picker') == 'a' -> route"), P(3, "extension:pick"));
        Assert.Equal([1], c.PoliciesAsking("pick").Select(p => p.Id));
        c.Extensions = [new ExtensionCode { Name = "pick", Code = "x" }];
        Assert.Contains("P1", c.SaveExtension(new() { Name = "choose" }, "pick"));
    }

    [Theory]
    [InlineData("extension(\"pick\") == \"pick\" -> route", "extension(\"r pick\") == \"pick\" -> route")]
    [InlineData("extension(on_fail: drop, name: 'pick') == 'a' -> route", "extension(on_fail: drop, name: 'r pick') == 'a' -> route")]
    [InlineData("const e = \"pick\"\nextension($e) == \"a\" -> route", "const e = \"r pick\"\nextension($e) == \"a\" -> route")]
    [InlineData("extension(\n  \"pick\"\n) == \"a\" -> route", "extension(\n  \"r pick\"\n) == \"a\" -> route")]
    [InlineData("use late, seen from extension \"pick\"\nlate(22) -> route", "use late, seen from extension \"r pick\"\nlate(22) -> route")]
    [InlineData("@place mitm\na.example -> run('pick')", "@place mitm\na.example -> run('r pick')")]
    [InlineData("# extension(\"pick\")\nexample.com", null)]
    [InlineData("a.example -> drop(reply: \"pick\")", null)]
    public void EveryWayToNameAnExtension(string rules, string? renamed)
    {
        var p = P(1, rules.Split('\n'));
        Assert.Equal(renamed is not null, Of(p).PoliciesAsking("pick").Count == 1);
        if (renamed is null) return;
        Extensions.AskInstead(p, "pick", "r pick");
        Assert.Equal(renamed, string.Join("\n", p.Domains.Skip(1)));
    }

    [Fact]
    public void HiddenByAllTraffic()
    {
        Assert.Equal(RulesText.HiddenNote("a.example\nb.example", 0), RulesText.HiddenNote("@rules 2\n# note\na.example\nb.example -> drop", 0));
        Assert.Null(RulesText.HiddenNote("@rules 2\n", 0));
    }

    [Fact]
    public void WithoutTheHelper()
    {
        var check = RulesText.Local("@rules 2\n# note\n\nif x {", RulesText.ModeSites, null);
        Assert.Equal(["rule", "comment", "blank", "rule"], check.Lines.Select(l => l.Kind));
        Assert.Equal(0, check.Errors);
    }

    [Fact]
    public void WhatTheHelperIsAsked()
    {
        Assert.Equal("""{"apps":["name:curl"],"text":"a.example","all_traffic":true,"lists":false,"mode":""}""", Json.Write(new RulesToConvert(["name:curl"], "a.example", AllTraffic: true)));
        var got = Json.Read<ConvertedRules>("""{"apps":null,"text":"@rules 2\n","notes":[{"rule":"app[tag=no]:b.example","text":"no app has the tag \"no\"","lost":true}],"lost":1}""");
        Assert.Empty(got.Apps);
        Assert.Equal((1, true, "app[tag=no]:b.example"), (got.Lost, got.Notes[0].Lost, got.Notes[0].Rule));
    }

    [Fact]
    public async Task TheSampleDataConvertsItsPolicy()
    {
        var demo = new DemoHelper();
        var p = (await demo.ConfigAsync()).Policies.Single(p => p.Id == 2);
        var got = await demo.ConvertRulesAsync(new(p.Apps, RulesText.Sites(p)));
        Assert.True(Hiss.Is(got.Text));
        var check = await demo.CheckRulesAsync(Hiss.Boxed(got.Text), RulesText.ModeSites, null, null);
        // The colours stand on the text they are for.
        var lines = Hiss.Lines(got.Text);
        Assert.All(check.Lines, l => Assert.All(l.Parts, part => Assert.True(part.Start + part.Len <= lines[l.Line - 1].Length)));
        Assert.Equal("redirect", lines[3].Substring(check.Lines[3].Parts[2].Start, check.Lines[3].Parts[2].Len));
    }

    [Theory]
    [InlineData("a.example", true)]
    [InlineData("ads.example -> drop", true)]
    [InlineData("app('curl') and a.example", false)]
    [InlineData("device('Laptop') -> drop", false)]
    public void StillBlockedByRulesForEveryProgram(string line, bool blocks)
    {
        var c = new ClientConfig
        {
            UseExits = true,
            Exits =
            [
                new() { Id = "e1", Name = "Strict", Tunnels = ["a"], Leak = new() { BlockQuic = true } },
                new() { Id = "e2", Name = "Open", Tunnels = ["a"] },
            ],
            Policies = [new() { Id = 2, Name = "Wide", Exit = "e1", Domains = Two(line) }, new() { Id = 3, Name = "Below", Exit = "e2", Domains = ["2.example"] }],
        };
        Assert.Equal(blocks, c.StillBlockedForExit(WideOption.Quic, "e2", null) is not null);
    }

    [Fact]
    public void TheMitmTabStaysAsItIsWritten()
    {
        var p = new Policy { Id = 1, Domains = ["@rules 2", "example.com"] };
        p.SetSites("@rules 2\n\nif x {\n  example.com\n}");
        Assert.Equal(["@rules 2", "", "if x {", "  example.com", "}"], p.Mitm);
        Assert.True(p.HasSites());
        // The first line alone says nothing.
        p.SetSites("@rules 2\n");
        Assert.Empty(p.Mitm);
        Assert.False(p.HasMitm());
        p.SetSites(" a.example \n\n");
        Assert.Equal(["a.example"], p.Mitm);
        p.Mitm = Two("# note");
        Assert.False(p.HasSites());
    }

    [Fact]
    public void ATabSaysTheVersionOfAPolicyWithoutRules()
    {
        var p = new Policy { Id = 1, Domains = Two(""), Mitm = Two("example.com") };
        p.SettleVersion();
        Assert.Empty(p.Domains);
        Assert.True(p.IsInHiss());
        Assert.True(p.TakesNothing());
        // Nothing else has the version, or there is more.
        foreach (var q in new Policy[] { new() { Domains = Two("") }, new() { Domains = Two("# note"), Mitm = Two("a.example") }, new() { Domains = Two(""), Mitm = Two("a.example"), Lists = ["x"] } })
        {
            q.SettleVersion();
            Assert.True(q.InHiss());
        }
    }

    [Fact]
    public void ARuleFromARequest()
    {
        Assert.Equal(Two("a.example -> drop"), RuleMaking.Adding("@rules 2\na.example -> drop\n", [], out var at));
        Assert.Equal(1, at);
        Assert.Equal(Two("b.example", "a.example -> drop"), RuleMaking.Adding("@rules 2\na.example -> drop\n", Two("b.example", ""), out at));
        Assert.Equal(2, at);
        // The first one that fits answers.
        Assert.Equal(Two("a.example -> fake('x')", "b.example"), RuleMaking.Adding("@rules 2\na.example -> fake('x')\n", Two("b.example"), out at));
        Assert.Equal(1, at);
        var c = Of(P(1, ""));
        Assert.True(RuleMaking.Fits("@rules 2\na.example", c.Policies[0]));
        Assert.False(RuleMaking.Fits("a.example", c.Policies[0]));
        c.AddRule("@rules 2\na.example -> drop\n", 1);
        Assert.Equal(Two("a.example -> drop"), c.Policies[0].Mitm);
    }

    [Theory]
    [InlineData("example.com -> run('clean')", true)]
    [InlineData("example.com -> run(extension: \"Clean\")", true)]
    [InlineData("# example.com -> run('clean')", false)]
    [InlineData("example.com -> run('cleaner')", false)]
    [InlineData("clean.example", false)]
    public void ExtensionsThatATabRuns(string line, bool runs)
    {
        var c = Of(new Policy { Id = 1, Mitm = Two(line) });
        Assert.Equal(runs, c.PoliciesAsking("clean").Count == 1);
    }

    [Fact]
    public async Task ALineOfVersion1InVersion2()
    {
        IHelperApi demo = new DemoHelper();
        Assert.Equal(("@rules 2\nnews.example/ads -> drop\n", null), await demo.InHissAsync("drop:news.example/ads"));
        var (rule, why) = await demo.InHissAsync("slow[delay=2s]:a.example");
        Assert.Null(rule);
        Assert.NotNull(why);
    }

    [Theory]
    [InlineData("@rules 2\n@rules 2\na.example", 9)]
    [InlineData("@rules 2\n\n @rules 2", 10)]
    [InlineData("@rules 2\na.example\n@rules 2", 0)]
    [InlineData("@rules 2\n@rules 3", 0)]
    // Pasted into a box that only had its first line.
    [InlineData("@rules 2.1\n@rules 2\na.example", 11)]
    [InlineData("a.example\n@rules 2", 0)]
    [InlineData("", 0)]
    public void AFirstLineThatWasPastedAgain(string text, int second) => Assert.Equal(second, Hiss.SecondHeader(text));

    static List<string> One(params string[] lines) => ["@rules 2.1", .. lines];
    static readonly string[] Block = ["@place mitm {", "  bank.example/a -> drop", "", "  if x {", "    c.example", "  }", "}"];

    [Theory]
    [InlineData("@rules 2", false)]
    [InlineData("@rules  2 # note", false)]
    [InlineData("\n@rules 2.1", true)]
    [InlineData("@rules 3", true)]
    [InlineData("a.example", false)]
    public void VersionsWithOneText(string text, bool newer) => Assert.Equal(newer, Hiss.IsNewer(text));

    [Fact]
    public void WhereRulesGo()
    {
        var (policy, mitm) = Hiss.Places(One(["a.example", .. Block, "@place policy {# mine", "b.example", "}", "if y {", "  d.example", "}"]));
        Assert.Equal(One("a.example", "b.example", "if y {", "  d.example", "}"), policy);
        Assert.Equal(["  bank.example/a -> drop", "", "  if x {", "    c.example", "  }"], mitm);
        (policy, mitm) = Hiss.Places(One("# note", "@place mitm", "a.example -> replace('{', 'x')", "b.example"));
        Assert.Equal(One("# note"), policy);
        Assert.Equal(2, mitm.Count);
        // In version 2 there are no places.
        Assert.Empty(Hiss.Places(Two("@place mitm", "a.example")).Mitm);
    }

    [Fact]
    public void MitmRulesAreNoRulesOfThePolicy()
    {
        var p = new Policy { Id = 1, Name = "P", Domains = One(["!left.example", "app('x') and y.example", .. Block]) };
        Assert.Equal(2, p.RuleCount());
        Assert.Equal(["!left.example"], Hiss.LeftOut(p.Domains));
        p.Domains = One(["@place mitm {", "a.example", "!b.example", "app('x') and c.example", "}"]);
        Assert.Empty(Hiss.Plain(p.Domains));
        Assert.Empty(Hiss.LeftOut(p.Domains));
        Assert.False(Hiss.NamesApps(p.Domains));
        Assert.True(p.TakesNothing());
        Assert.True(p.HasSites());
        Assert.True(p.HasMitm());
        Assert.Equal(["a.example"], Hiss.Plain(One("a.example", "b.example", "then c.example -> drop", "d.example else", "e.example")));
        Assert.Null(RulesText.HiddenNote("@rules 2.1\n@place mitm\na.example", 0));
        Assert.Contains("@place mitm", RulesText.HiddenNote("@rules 2.1\na.example", 0));
    }

    [Fact]
    public void AddsToOneText()
    {
        Assert.Equal(One(["a.example", .. Block[..^1], "  new.example -> drop", "}"]), Hiss.WithMitm(One(["a.example", .. Block]), ["new.example -> drop"], out var at));
        Assert.Equal(8, at);
        Assert.Equal(One("a.example", "", "@place mitm {", "  new.example", "}"), Hiss.WithMitm(One("a.example", ""), ["new.example"], out at));
        Assert.Equal(4, at);
        Assert.Equal(One("@place mitm {", "  a.example", "  new.example", "}"), Hiss.WithMitm(One("@place mitm", "a.example"), ["new.example"], out at));
        Assert.Equal(3, at);
        // A block that is not finished is left alone.
        Assert.Equal(One("@place mitm {", "a.example", "", "@place mitm {", "  new.example", "}"), Hiss.WithMitm(One("@place mitm {", "a.example"), ["new.example"], out _));
        Assert.Equal("@rules 2.1\n@place mitm {\n  a.example\n}\nb.example", Hiss.WithRule("@rules 2.1\n@place mitm\na.example\n", "b.example"));
        Assert.Equal("@rules 2.1\na.example\nb.example", Hiss.WithRule("@rules 2.1\n@place policy\na.example", "b.example"));
        Assert.Equal("a.example\nb.example", Hiss.WithRule("a.example\n", "b.example"));
        Assert.Equal("b.example", Hiss.WithRule("", "b.example"));
    }

    [Fact]
    public void ARuleFromARequestInOneText()
    {
        var c = Of(new Policy { Id = 1, Domains = One("a.example") }, new Policy { Id = 2, From = new(), Domains = One("a.example") });
        c.AddRule("@rules 2\nb.example -> fake('x')\n", 1);
        Assert.Equal(One("a.example", "", "@place mitm {", "  b.example -> fake('x')", "}"), c.Policies[0].Domains);
        Assert.Empty(c.Policies[0].Mitm);
        // The rules of a router's policy are the router's.
        c.AddRule("@rules 2\nb.example -> drop\n", 2);
        Assert.Equal(One("a.example"), c.Policies[1].Domains);
        Assert.Equal(Two("b.example -> drop"), c.Policies[1].Mitm);
    }

    [Fact]
    public void Pasted()
    {
        Assert.Equal("@place mitm {\n  a.example\n}", Hiss.ToPaste("@rules 2.1\n@place mitm\na.example\n"));
        Assert.Equal("a.example", Hiss.ToPaste("@rules 2.1\n\n@place policy\na.example"));
        Assert.Equal("a.example", Hiss.ToPaste("a.example"));
        // What its order says would be lost.
        Assert.Equal("@rules 2\na.example", Hiss.ToPaste("@rules 2\na.example"));
    }

    [Fact]
    public void AListWaitsInItsPolicies()
    {
        var c = Of(new Policy { Id = 1, Name = "A", Domains = One("a.example"), Lists = ["L"] }, P(2, "a.example"), new Policy { Id = 3, Name = "C", From = new(), Domains = Two("a.example"), Lists = ["L"] });
        c.RuleLists = [new() { Name = "L", Domains = One("b.example") }];
        c.HoldList("L");
        Assert.Null(c.Policies[0].MitmHeld);
        c.RuleLists[0].Domains = One("@place mitm", "b.example");
        c.HoldList("L");
        Assert.Equal([true, null, null], c.Policies.Select(p => p.MitmHeld));
        Assert.Equal(["A"], c.PoliciesWaiting().Select(p => p.Name));
        // A policy for apps would take all of theirs, without a rule for it in its list.
        c.RuleLists[0].Domains = One("b.example");
        Assert.NotNull(c.SaveList(new() { Name = "L", Domains = One("@place mitm", "b.example") }, "L"));
    }

    [Theory]
    [InlineData("@place mitm { b.example }", "", "b.example")]
    [InlineData("@place mitm {|  b.example }|a.example", "a.example", "b.example")]
    [InlineData("@place mitm {|b.example, c.example,# }|d.example|}", "", "b.example, c.example,# }|d.example")]
    [InlineData("@place mitm {# note }|  b.example|}", "", "b.example")]
    [InlineData("/[/{]x/ -> drop|@place mitm {|b.example|}", "/[/{]x/ -> drop", "b.example")]
    [InlineData("@place mitm {|if b.example/news { b.example/x -> drop }|c.example|}", "", "if b.example/news { b.example/x -> drop }|c.example")]
    [InlineData("a.example -> fake('{', headers: \"}\") # }|@place mitm { b.example } # note|d.example", "a.example -> fake('{', headers: \"}\") # }|d.example", "b.example")]
    public void BlocksInEveryForm(string text, string policy, string mitm)
    {
        var lines = One(text.Split('|'));
        var (p, m) = Hiss.Places(lines);
        Assert.Equal(policy, string.Join("|", p.Skip(1)));
        Assert.Equal(mitm, string.Join("|", m.Select(l => l.Trim())));
        Assert.Equal((policy + "|" + mitm).Split('|').Count(l => l.Length > 0), Hiss.RulesIn([.. lines]));
        Assert.True(Hiss.MayHaveMitm(lines));
        if (policy.Length == 0) Assert.Empty(Hiss.Plain(lines));
    }

    [Fact]
    public void WhatCanNeedAYes()
    {
        Assert.False(Hiss.MayHaveMitm(One("mitm.example", "# no rules for interception")));
        Assert.False(Hiss.MayHaveMitm(Two("@place mitm")));
        // Also what cannot be read here.
        Assert.True(Hiss.MayHaveMitm(One("a.example; @place mitm{b.example}")));
    }

    [Fact]
    public void WhatTheEditorDidNotShowWaits()
    {
        ClientConfig Made(bool mitm, bool held) => new()
        {
            RuleLists = [new RuleList { Name = "L", Domains = mitm ? One("@place mitm {", "b.example", "}") : One("b.example") }],
            Policies = [new Policy { Id = 1, Domains = One("a.example"), MitmHeld = held ? true : null }],
        };
        bool? Held(ClientConfig now, ClientConfig shown, params string[] lists)
        {
            var p = new Policy { Id = 1, Domains = One("a.example"), Lists = [.. lists] };
            now.HoldUnseen(p, shown);
            return p.MitmHeld;
        }
        Assert.True(Held(Made(true, false), Made(false, false), "L"));
        Assert.True(Held(Made(true, true), Made(true, false), "L"));
        // What was shown had its question there.
        Assert.Null(Held(Made(true, false), Made(true, false), "L"));
        Assert.Null(Held(Made(true, true), Made(true, true), "L"));
        Assert.Null(Held(Made(true, false), Made(false, false)));
        Assert.Null(Held(Made(false, false), Made(true, false), "L"));
    }
}
