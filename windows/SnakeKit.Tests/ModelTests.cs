using System.Text.Json.Nodes;
using SnakeKit;
using Xunit;

/// The policy model: an action per place, folders and defaults, rules.
public class ModelTests
{
    private const string Key = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=";

    private static ClientConfig Places() =>
        Json.Read<ClientConfig>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "config-places.json")));

    [Theory]
    [InlineData("""{"took_ms":120}""", "120 ms")]
    [InlineData("""{"took_ms":0}""", "0 ms")]
    [InlineData("""{"took_ms":2345}""", "2.3 s")]
    [InlineData("{}", null)]
    public void HowLongTheAnswerTook(string json, string? text) => Assert.Equal(text, Json.Read<FlowRecord>(json).Took);

    [Fact]
    public void ActivityRowsKeepTheirKeys()
    {
        var t = DateTimeOffset.Parse("2026-12-12T09:40:01Z");
        FlowRecord Rec(int s, string dst) => new() { Time = t.AddSeconds(s), Network = "tcp", Dst = dst, App = new AppInfo { Pid = 7 } };
        // Oldest first, two alike in the same instant.
        List<FlowRecord> before = [Rec(0, "old"), Rec(1, "a"), Rec(1, "a"), Rec(2, "b")];
        var keys = FlowRecord.RowKeys(before);
        Assert.Equal(4, keys.Distinct().Count());
        // The oldest dropped, a new one added, and one that got no answer.
        before[3].NoAnswer = true;
        var after = FlowRecord.RowKeys([.. before.Skip(1), Rec(3, "c")]);
        Assert.Equal(keys.Skip(1), after.Take(3));
        Assert.Equal(4, after.Distinct().Count());
    }

    /// Network numbers have 32 bits: the settings still load with one
    /// that is larger than an int holds.
    [Fact]
    public void LargeNetworkNumbers()
    {
        var c = Json.Read<ClientConfig>("""{"policies":[{"id":1,"name":"x","asns":[4200000000]}],"rule_lists":[{"name":"l","asns":[4200000000]}]}""");
        Assert.Equal([4200000000], c.Policies[0].Asns);
        Assert.Equal([4200000000], c.RuleLists[0].Asns);
        Assert.Contains("4200000000", Json.Write(c.Policies[0]));
        // The check without the helper: such a number can be typed, a larger one not.
        Assert.Null(RulesText.FirstError(RulesText.Local("asn:4200000000\nasn:AS4294967295", RulesText.ModeSites, null), "Sites"));
        Assert.StartsWith("Line 1 ", RulesText.FirstError(RulesText.Local("asn:4294967296", RulesText.ModeSites, null), "Sites"));
    }

    [Fact]
    public void EnterIsANewLineUntilAWordIsStarted()
    {
        foreach (var (text, fits) in new[] { ("", true), ("drop:or:(", true), ("a.com\nor:(b.com, ", true), ("if:a.com;", true), ("drop[type=reject;", false), ("drop:", false), ("drop[ttl=1h]:or:(", true) })
            Assert.Equal(fits, RuleCompletion.NewLineFits(text, text.Length));
        Assert.True(RuleCompletion.GoesOn(new RuleItem { Text = "drop:" }, "DR"));
        Assert.False(RuleCompletion.GoesOn(new RuleItem { Text = "drop:" }, "di"));
        Assert.False(RuleCompletion.GoesOn(new RuleItem { Text = "or:(" }, "or:("));
    }

    [Fact]
    public void RoutersAreFoundByNameGroupAndTag()
    {
        var r = Json.Read<RouterLink>("""{"key":"k","name":"Café","group":"Paris","tags":["family","fibre"],"other":1}""");
        Assert.True(r.Matches("") && r.Matches(" cafe ") && r.Matches("PAR") && r.Matches("fib"));
        Assert.False(r.Matches("office"));
        Assert.Contains("\"tags\":[\"family\",\"fibre\"]", Json.Write(r).Replace(" ", ""));
        Assert.Equal(["work", "home lab"], RouterLink.TagsOf(" work, home lab,,work\uFF0C"));
        Assert.Empty(RouterLink.TagsOf(""));
    }

    [Fact]
    public void ReadsWhatTheCoreWrites()
    {
        var c = Places();
        var browsers = c.Policies[0];
        Assert.Equal(PolicyKind.Tunnel, browsers.Kind);
        Assert.Equal(Words.RouterPolicy, browsers.AtRouters![Key].Action);
        Assert.Equal("Tokyo Apps", browsers.AtRouters[Key].RouterPolicy);
        Assert.Equal(Words.Direct, browsers.OtherRouters!.Action);
        Assert.Equal(Words.Ipv6Block, browsers.Leak!.Ipv6);
        Assert.Equal(Words.DnsAnnounced, browsers.Leak.DnsServer);
        var work = c.Policies[1];
        Assert.Equal(PolicyKind.Via, work.Kind);
        Assert.Equal(Key, work.Via);
        Assert.Equal(Words.FallbackBlock, work.ViaFallback);
        Assert.Equal("Work", work.Folder);
        Assert.True(c.Policies[2].AllTraffic);
        Assert.False(c.Policies[2].KillSwitch);
        Assert.Equal("tokyo", c.Routers[0].Tunnel);
        Assert.Equal(["Tokyo Apps"], c.Routers[0].Offered);
        Assert.Equal(Words.Always, c.BlockDot);
        Assert.False(c.DohCanary);
        Assert.True(c.Global!.KillSwitch);
        Assert.Equal("10.0.0.53", c.Folders[0].Leak!.DnsServer);
    }

    [Fact]
    public void SaysWhereAConnectionGoes()
    {
        var c = new ClientConfig { Tunnels = [new Tunnel { Id = "a", Name = "Tokyo" }, new Tunnel { Id = "b", Name = "Office" }] };
        string Say(string json) => Json.Read<Verdict>(json).Describe(c);
        Assert.Equal("No policy matches it. It goes out directly.", Say("""{"action":"direct","matched":false}"""));
        Assert.Equal("Policy \u201cAds\u201d (rule ads.example.org) blocks it.", Say("""{"action":"block","policy_name":"Ads","rule":"ads.example.org","matched":true,"place":"away"}"""));
        Assert.Equal("Policy \u201cBank\u201d (the program itself) sends it out directly.", Say("""{"action":"direct","policy_name":"Bank","rule":"app","matched":true}"""));
        Assert.Equal($"Policy \u201cWork\u201d (all traffic) sends it through {c.TunnelLabel("a")}, then {c.TunnelLabel("b")}. When no tunnel works, it is blocked.",
            Say("""{"action":"tunnel","policy_name":"Work","tunnels":["a","b"],"kill_switch":true,"rule":"all","matched":true}"""));
        Assert.Equal($"Policy \u201cW\u201d is for the router \u201cHome\u201d and tries {c.TunnelLabel("a")}, then {c.TunnelLabel("b")}. When no tunnel works, it goes out directly.",
            Say("""{"action":"tunnel","policy_name":"W","tunnels":["a","b"],"via":"Home","matched":true}"""));
        Assert.Equal("Policy \u201cW\u201d is for the router \u201cHome\u201d, but has no tunnel to it.", Say("""{"action":"tunnel","policy_name":"W","via":"Home","matched":true}"""));
        Assert.Equal("Policy \u201cW\u201d has no tunnel to send it through.", Say("""{"action":"tunnel","policy_name":"W","tunnels":null,"matched":true}"""));
        Assert.Equal("Policy \u201cW\u201d hands it to the router\u2019s policy \u201cTV\u201d.\nDecided for the network of \u201cHome\u201d.",
            Say("""{"action":"router","policy_name":"W","router_policy":"TV","matched":true,"place":"Home"}"""));
    }

    [Fact]
    public void WritesBackTheSameSettings()
    {
        var text = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "config-places.json"));
        var before = JsonNode.Parse(text)!;
        var after = JsonNode.Parse(Json.Write(Json.Read<ClientConfig>(text)))!;
        // Everything the core wrote is still there with the same value
        // (the app may add empty lists, which the core reads as nothing).
        void Same(JsonNode? a, JsonNode? b, string at)
        {
            switch (a)
            {
                case JsonObject o:
                    foreach (var (k, v) in o)
                    {
                        if (v is null) continue;
                        Assert.True(b is JsonObject bo && bo.ContainsKey(k), $"{at}.{k} was lost");
                        Same(v, b![k], $"{at}.{k}");
                    }
                    break;
                case JsonArray arr:
                    Assert.Equal(arr.Count, (b as JsonArray)?.Count);
                    for (var i = 0; i < arr.Count; i++) Same(arr[i], b![i], $"{at}[{i}]");
                    break;
                default:
                    Assert.Equal(a?.ToJsonString(), b?.ToJsonString());
                    break;
            }
        }
        Same(before, after, "config");
    }

    [Fact]
    public void PolicyOverFolderOverDefaults()
    {
        var c = Places();
        var browsers = c.Policies[0];
        var work = c.Policies[1];
        // No own kill switch: the defaults' counts.
        Assert.True(c.KillSwitchOf(browsers));
        Assert.False(c.KillSwitchOf(c.Policies[2]));
        // Leak: the policy's IPv6, the defaults' QUIC.
        var l = c.LeakOf(browsers);
        Assert.Equal(Words.Ipv6Block, l.Ipv6);
        Assert.True(l.BlockQuic);
        Assert.Null(l.BlockDoh);
        // In the folder: its DNS server and its "allow" for DoH, the defaults' QUIC.
        l = c.LeakOf(work);
        Assert.Equal("10.0.0.53", l.DnsServer);
        Assert.False(l.BlockDoh);
        Assert.True(l.BlockQuic);
        // Tunnels: none of its own, so the folder's.
        Assert.Equal(["tokyo"], c.TunnelsOf(work));
        Assert.Contains("Work", c.PoliciesUsing("tokyo"));
        c.Folders[0].Off = true;
        Assert.False(c.IsOn(work));
        Assert.True(c.IsOn(browsers));
    }

    [Fact]
    public void TidyDropsWhatSaysNothing()
    {
        var p = new Policy { Id = 1, Via = Key, ViaFallback = Words.FallbackBlock, AllTraffic = false, Folder = " ", Leak = new Leak(), OtherRouters = new Place() };
        p.AtRouters = new() { [Key] = new Place() };
        p.Tidy();
        Assert.Null(p.Via);
        Assert.Null(p.ViaFallback);
        Assert.Null(p.AllTraffic);
        Assert.Null(p.Folder);
        Assert.Null(p.Leak);
        Assert.Null(p.OtherRouters);
        Assert.Null(p.AtRouters);
        var text = Json.Write(p);
        Assert.DoesNotContain("at_routers", text);
        Assert.DoesNotContain("leak", text);
    }

    [Fact]
    public void RulesAsOneList()
    {
        var p = new Policy { Apps = ["children:name:chrome"], ExcludeApps = ["pid:7"], Domains = ["example.org"], Asns = [13335], Cidrs = ["10.0.0.0/8"], Lists = ["ads"] };
        var rules = Rule.Of(p);
        Assert.Equal([RuleKind.Program, RuleKind.NotProgram, RuleKind.Site, RuleKind.Asn, RuleKind.Range, RuleKind.List], rules.Select(r => r.Kind));
        Assert.Equal("AS13335", rules[3].Value);
        rules.Add(new Rule(RuleKind.Asn, "as15169"));
        rules.Add(new Rule(RuleKind.Site, " example.net "));
        rules.Add(new Rule(RuleKind.Site, ""));
        var q = new Policy();
        Assert.Null(Rule.Apply(q, rules));
        Assert.Equal(["children:name:chrome"], q.Apps);
        Assert.Equal(["pid:7"], q.ExcludeApps);
        Assert.Equal(["example.org", "example.net"], q.Domains);
        Assert.Equal([13335, 15169], q.Asns);
        Assert.Equal(["10.0.0.0/8"], q.Cidrs);
        Assert.Equal(["ads"], q.Lists);
        Assert.NotNull(Rule.Apply(q, [new Rule(RuleKind.Asn, "cloudflare")]));
    }

    [Theory]
    [InlineData(@"C:\Program Files\Mozilla Firefox\firefox.exe", RuleKind.Program)]
    [InlineData("name:/^python3(\\.\\d+)?$/", RuleKind.Program)]
    [InlineData("pid:4321", RuleKind.Program)]
    [InlineData("children:name:code", RuleKind.Program)]
    [InlineData("children[depth=2]:name:code", RuleKind.Program)]
    [InlineData("curl.exe", RuleKind.Program)]
    [InlineData("AS13335", RuleKind.Asn)]
    [InlineData("203.0.113.0/24", RuleKind.Range)]
    [InlineData("2001:db8::/32", RuleKind.Range)]
    [InlineData("192.0.2.7", RuleKind.Range)]
    [InlineData(@"folder:C:\Tools", RuleKind.Program)]
    [InlineData(@"exact:C:\Windows\System32\curl.exe", RuleKind.Program)]
    [InlineData(@"where:C:\Users\*\Downloads\**", RuleKind.Program)]
    [InlineData("children:where:~node_modules", RuleKind.Program)]
    [InlineData("where:re:^c:\\\\games\\\\", RuleKind.Program)]
    [InlineData("example.com", RuleKind.Site)]
    [InlineData("*.example.org", RuleKind.Site)]
    [InlineData("asus.com", RuleKind.Site)]
    public void GuessesTheKindOfATypedRule(string text, RuleKind want) => Assert.Equal(want, Rule.Guess(text));

    [Fact]
    public void FoldersKeepTheirPoliciesTogether()
    {
        var c = new ClientConfig
        {
            Policies =
            [
                new Policy { Id = 1, Name = "a", Folder = "Work" },
                new Policy { Id = 2, Name = "b" },
                new Policy { Id = 3, Name = "c", Folder = "Work" },
                new Policy { Id = 4, Name = "d" },
            ],
            Folders = [new Folder { Name = "Work" }],
        };
        // An edit that keeps the folder keeps the place.
        c.Put(new Policy { Id = 2, Name = "b2" });
        Assert.Equal([1, 2, 3, 4], c.Policies.Select(p => p.Id));
        // Entering a folder: after the last thing in that folder (the
        // list is read as a tree, so Work's policies come together first).
        c.Put(new Policy { Id = 4, Name = "d", Folder = "Work" });
        Assert.Equal([1, 3, 4, 2], c.Policies.Select(p => p.Id));
        c.Put(new Policy { Id = 2, Name = "b2", Folder = "Work" });
        Assert.Equal([1, 3, 4, 2], c.Policies.Select(p => p.Id));
        // A new policy goes last, or after its folder's last.
        c.Put(new Policy { Id = 5, Name = "e" });
        c.Put(new Policy { Id = 6, Name = "f", Folder = "Work" });
        Assert.Equal([1, 3, 4, 2, 6, 5], c.Policies.Select(p => p.Id));
        // At an end of the list an arrow does nothing.
        Assert.False(c.Step(ListRow.OfPolicy(5), 1));
        Assert.True(c.Step(ListRow.OfPolicy(6), -1));
        Assert.Equal([1, 3, 4, 6, 2, 5], c.Policies.Select(p => p.Id));
        Assert.Equal(["Work"], c.FolderNames());
        c.RenameFolder("Work", "Office");
        Assert.All(c.Policies.Where(p => p.Id != 5), p => Assert.Equal("Office", p.Folder));
        Assert.Equal("Office", c.Folders[0].Name);
        c.RenameFolder("Office", "");
        Assert.Empty(c.Folders);
        Assert.All(c.Policies, p => Assert.Null(p.Folder));
    }

    [Fact]
    public void ForgettingARouterAndATunnel()
    {
        var c = Places();
        c.RemoveTunnel("tokyo");
        Assert.Empty(c.Tunnels);
        Assert.Empty(c.Policies[0].Tunnels);
        Assert.Null(c.Folders[0].Tunnels);
        Assert.Null(c.Routers[0].Tunnel);
        c.Profiles = [new Profile { Id = 1, Name = "Home", Routers = [Key], Policies = [.. c.Policies.Select(p => p.Id)] }];
        c.ForgetRouter(Key);
        Assert.Null(c.Profiles[0].Routers);
        Assert.Equal(c.Policies.Select(p => p.Id), c.Profiles[0].Policies);
        Assert.Empty(c.Routers);
        Assert.Null(c.Policies[0].AtRouters);
        Assert.NotEqual(PolicyKind.Via, c.Policies[1].Kind);
        Assert.Null(c.Policies[1].Via);
    }

    [Fact]
    public void WhatWentThroughAForgottenRouterLeavesNoOtherWay()
    {
        static Policy Via(int id, string key, bool block, params string[] tunnels) =>
            new() { Id = id, Action = Words.Via, Via = key, ViaFallback = block ? Words.FallbackBlock : null, Tunnels = [.. tunnels] };
        static Place At(string action, string? via = null) => new() { Action = action, Via = via };
        var c = new ClientConfig { Mode = "connected", Routers = [new RouterLink { Key = "k1" }, new RouterLink { Key = "k2" }] };
        var third = Via(4, "k1", true);
        third.AtRouters = new() { ["k2"] = At(Words.RouterPolicy) };
        var second = Via(2, "k1", true, "t");
        second.KillSwitch = false;
        c.Policies =
        [
            new() { Id = 1, Tunnels = ["t"], AtRouters = new() { ["k1"] = At(Words.Direct), ["k2"] = At(Words.Via, "k1") }, OtherRouters = At(Words.Direct) },
            second,
            Via(3, "k1", false, "t"),
            third,
            Via(5, "k1", false),
            new() { Id = 6, KillSwitch = true, AtRouters = new() { ["k1"] = At(Words.RouterPolicy) } },
            Via(7, "k2", true),
        ];
        c.ForgetRouter("k1");
        var p = c.Policies;
        // Its tunnels, not what "other routers" says, which is out directly.
        Assert.Equal(Words.Tunnel, Assert.Single(p[0].AtRouters!).Value.Action);
        Assert.Equal(Words.Direct, p[0].OtherRouters!.Action);
        // Blocked without the router before: the kill switch now.
        Assert.Equal((PolicyKind.Tunnel, true, null, Words.Tunnel), (p[1].Kind, p[1].KillSwitch, p[1].ViaFallback, p[1].OtherRouters!.Action));
        Assert.Equal((PolicyKind.Tunnel, (bool?)null), (p[2].Kind, p[2].KillSwitch));
        // No tunnels: never out directly where it was not allowed to.
        Assert.Equal((PolicyKind.Block, Words.RouterPolicy), (p[3].Kind, p[3].AtRouters!["k2"].Action));
        Assert.Equal((PolicyKind.Direct, null), (p[4].Kind, p[4].Via));
        Assert.Equal((PolicyKind.Block, null, Words.RouterDecides), (p[5].Kind, p[5].AtRouters, p[5].OtherRouters!.Action));
        Assert.Equal((PolicyKind.Via, "k2", Words.FallbackBlock), (p[6].Kind, p[6].Via, p[6].ViaFallback));
    }

    [Fact]
    public void TheFallbackStaysWhileAPlaceGoesViaARouter()
    {
        var p = new Policy { Id = 1, Tunnels = ["t"], ViaFallback = Words.FallbackBlock, AtRouters = new() { ["k2"] = new() { Action = Words.Via, Via = "k1" } } };
        p.Tidy();
        Assert.Equal(Words.FallbackBlock, p.ViaFallback);
        p.AtRouters = null;
        p.Tidy();
        Assert.Null(p.ViaFallback);
    }

    [Fact]
    public async Task DemoStopsStartsAndCopies()
    {
        var d = new DemoHelper();
        Assert.Null((await d.StatusAsync()).Stopped);
        Assert.True((await d.StopAsync()).Stopped);
        Assert.Null((await d.StartAsync()).Stopped);
        var ask = await d.CopiesAsync();
        Assert.Equal(4, ask.Enter);
        Assert.Empty(ask.Policies);
        var wrong = await d.CopiesAsync([0, 0, 0, 0]);
        Assert.Equal(4, wrong.Enter);
        Assert.NotNull(wrong.Problem);
        var copies = await d.CopiesAsync([5, 5, 0, 63]);
        Assert.Equal(0, copies.Enter);
        Assert.Equal(["Tokyo Apps", "Work"], copies.Policies.Select(c => c.Name));
        var made = await d.CopyAsync(["Tokyo Apps"], copies.Id);
        var p = Assert.Single(made);
        Assert.Equal(["tokyo"], p.Tunnels);
        Assert.Equal("Home", p.Folder);
        await Assert.ThrowsAsync<HelperException>(() => d.SnakeyImportAsync("hello", "pc"));
        var cfg = await d.ConfigAsync();
        var t = cfg.AddSnakey("Home server", (await d.SnakeyImportAsync("snakey-invite:abc", "pc")).Conf);
        Assert.Equal("home-server", t.Id);
        Assert.Equal(TunnelType.Snakey, t.Type);
    }

    /// A policy must not go out directly because the only tunnel it had,
    /// though not by name, was removed.
    [Fact]
    public void ATunnelThatIsTheOnlyWayIsInUse()
    {
        var c = new ClientConfig
        {
            Tunnels = [new Tunnel { Id = "home", Name = "Home" }, new Tunnel { Id = "spare", Name = "Spare" }],
            Routers = [new RouterLink { Key = "k", Name = "Flat", Tunnel = "home" }],
        };
        List<string> Users(string id, Policy p)
        {
            c.Policies = [p];
            return c.PoliciesKeeping(id).names;
        }
        Policy Via(string? fallback, params string[] own) => new() { Id = 1, Name = "Via", Action = Words.Via, Via = "k", ViaFallback = fallback, Tunnels = [.. own] };
        Assert.Equal(["Via"], Users("home", Via(null)));
        Assert.False(c.PoliciesKeeping("home").byName);
        Assert.Empty(Users("spare", Via(null)));
        // Its traffic would be blocked for good; or its own tunnels carry it on.
        Assert.Equal(["Via"], Users("home", Via(Words.FallbackBlock, "spare")));
        Assert.Empty(Users("home", Via(null, "spare")));
        Assert.Equal(["Via"], Users("spare", Via(null, "spare")));
        Assert.True(c.PoliciesKeeping("spare").byName);
        // The other tunnel is off: it carries nothing.
        c.Tunnels[1].Enabled = false;
        Assert.Equal(["Via"], Users("home", Via(null, "spare")));
        c.Tunnels[1].Enabled = true;
        // Only at another router's network.
        Assert.Equal(["There"], Users("home", new Policy { Id = 1, Name = "There", Action = Words.Direct, OtherRouters = new Place { Action = Words.Via, Via = "k" } }));
        // From the Default page: as long as it is the last one there.
        c.Global = new Settings { Tunnels = ["home", "spare"] };
        Assert.Empty(Users("home", new Policy { Id = 1, Name = "Default" }));
        Assert.Equal(["Default"], c.PoliciesUsing("home"));
        c.Global = new Settings { Tunnels = ["home"] };
        Assert.Equal(["Default"], Users("home", new Policy { Id = 1, Name = "Default" }));
        Assert.Empty(Users("home", new Policy { Id = 1, Name = "Default", Action = Words.Direct }));
        // A list that no place uses keeps nothing.
        Assert.Empty(Users("home", new Policy { Id = 1, Name = "Default", Action = Words.Direct, Tunnels = ["home"] }));
    }

    [Fact]
    public void RemovingATunnelClearsOtherDns()
    {
        var c = new ClientConfig { Tunnels = [new Tunnel { Id = "home", Name = "Home" }], OtherDns = "home" };
        c.RemoveTunnel("home");
        Assert.Null(c.OtherDns);
        Assert.DoesNotContain("other_dns", Json.Write(c));
    }

    [Fact]
    public void ReadsALookupRecord()
    {
        var r = Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00.123456789Z","network":"udp","app":{"pid":9},"dst":"198.18.0.2:53","name":"example.org","verdict":{"action":"tunnel"},"via":"home","lookup":true,"answers":["93.184.215.14"]}""");
        Assert.True(r.IsLookup);
        Assert.Equal(["93.184.215.14"], r.Answers);
        Assert.False(Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"direct"}""").IsLookup);
    }

    [Fact]
    public void ReadsAReverseName()
    {
        Assert.Equal("host.example", Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00Z","network":"tcp","dst":"203.0.113.9:80","reverse_name":"host.example","via":"home"}""").ReverseName);
        Assert.Null(Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"direct"}""").ReverseName);
    }

    [Fact]
    public void TunnelNamesDifferWithinAType()
    {
        var c = new ClientConfig();
        c.Tunnels.Add(new Tunnel { Id = "a", Name = "Tokyo", Type = TunnelType.WireGuard });
        c.Tunnels.Add(new Tunnel { Id = "b", Name = "Tokyo", Type = TunnelType.OpenVPN });
        Assert.Equal("Tokyo (WireGuard)", c.TunnelLabel("a"));
        Assert.Equal("Tokyo (OpenVPN)", c.Tunnels[1].Label);
        Assert.Equal("gone", c.TunnelLabel("gone"));
        Assert.NotNull(c.NameTaken(" tokyo ", TunnelType.WireGuard));
        Assert.Null(c.NameTaken("Tokyo", TunnelType.WireGuard, exceptId: "a"));
        Assert.Null(c.NameTaken("Tokyo", TunnelType.Snakey));
        Assert.Equal("Tokyo 2 (WireGuard)", c.AddTunnel("Tokyo.conf", "[Interface]\n").Label);
        Assert.Equal("Tokyo 3", c.FreeName("Tokyo", TunnelType.WireGuard));
        Assert.Equal("Tokyo", c.AddSnakey("Tokyo", "{}").Name);
    }

    [Fact]
    public void SnakeyStatusNamesItsProtocol()
    {
        var t = Json.Read<TunnelStatus>("""{"id":"lab","name":"Lab","type":"snakey","running":true,"protocol":"Mamba","rx":0,"tx":0}""");
        Assert.Equal("Connected over Mamba", t.ShortState);
        Assert.Equal("Lab (Snakey)", t.Label);
    }

    [Fact]
    public void FoldersMoveAsABlock()
    {
        var c = new ClientConfig
        {
            Policies =
            [
                new Policy { Id = 1, Name = "a" },
                new Policy { Id = 2, Name = "b", Folder = "Work" },
                new Policy { Id = 3, Name = "c", Folder = "Work" },
                new Policy { Id = 4, Name = "d", Folder = "Home" },
                new Policy { Id = 5, Name = "e" },
            ],
            Folders = [new Folder { Name = "Work" }, new Folder { Name = "Home" }],
        };
        string Shape() => string.Join(" ", c.Policies.Select(p => p.Id + (p.Folder is null ? "" : p.Folder[..1])));
        var work = ListRow.OfFolder("Work");
        Assert.True(c.Step(work, -1));
        Assert.Equal("2W 3W 1 4H 5", Shape());
        Assert.False(c.CanStep(work, -1));
        Assert.True(c.Step(work, 1));
        // A closed folder is passed in one step, with all in it.
        Assert.True(c.Step(work, 1, f => f == "Home"));
        Assert.Equal("1 4H 2W 3W 5", Shape());
        Assert.Equal(["Home", "Work"], c.Folders.Select(f => f.Name));
        // An open one is entered: going up, Work goes in at Home's end.
        Assert.True(c.Step(work, -1));
        Assert.Equal("Home", c.Folders.First(f => f.Name == "Work").Parent);
        Assert.Equal("1 4H 2W 3W 5", Shape());
        Assert.Equal(2, new PolicyTree(c).Depth(ListRow.OfPolicy(2)));
        // Past Home's policy, then out at Home's top edge.
        Assert.True(c.Step(work, -1));
        Assert.Equal("1 2W 3W 4H 5", Shape());
        Assert.True(c.Step(work, -1));
        Assert.Null(c.Folders.First(f => f.Name == "Work").Parent);
        Assert.False(c.CanStep(ListRow.OfFolder("Empty"), 1));
    }

    /// As TestEncryptedDNSOwnChoice in snake-core (decide/leak_test.go).
    [Fact]
    public void OwnEncryptedDnsWins()
    {
        var p = new Policy { Id = 1, Name = "P", Folder = "F", Leak = new Leak { BlockDot = true } };
        var c = new ClientConfig { Policies = [p], Folders = [new Folder { Name = "F" }], Global = new Settings { Leak = new Leak() } };
        (bool? own, bool above, bool canary) Now()
        {
            var above = c.DeviceDns(c.Inherited("F").leak);
            return (c.LeakOf(p).BlockDot, above.dot, above.canary);
        }
        // A value nobody chose for this policy counts only while policies decide.
        Assert.Equal((true, false, true), Now());
        c.BlockDot = Words.Never;
        Assert.Equal((null, false, true), Now());
        c.BlockDot = Words.Always;
        p.Leak = new Leak { BlockDot = false };
        Assert.Equal((null, true, true), Now());
        // One chosen wins.
        p.Leak.OwnDot = true;
        Assert.Equal((false, true, true), Now());
        Assert.Contains("\"own_dot\":true", Json.Write(p));
        // The folder's own choice comes next, also past a value nobody chose.
        p.Leak = new Leak { BlockDot = true };
        c.Folders[0].Leak = new Leak { BlockDot = false, OwnDot = true, DohCanary = false };
        Assert.Equal((false, false, false), Now());
        // The global settings cannot win over the device-wide mode.
        (c.Global!.Leak, c.Folders[0].Leak) = (c.Folders[0].Leak, null);
        Assert.Equal((null, true, true), Now());
    }

    [Fact]
    public void NestedFolders()
    {
        var c = new ClientConfig
        {
            Global = new Settings { Tunnels = ["g"], KillSwitch = false, Leak = new Leak { BlockDot = true } },
            Policies = [new Policy { Id = 1, Name = "deep", Folder = "Inner" }, new Policy { Id = 2, Name = "top" }],
            Folders =
            [
                new Folder { Name = "Inner", Parent = "Outer", Leak = new Leak { BlockQuic = true } },
                new Folder { Name = "Outer", Tunnels = ["o"], KillSwitch = true },
                new Folder { Name = "Empty", At = 1 },
            ],
        };
        var deep = c.Policies[0];
        // Settings from the innermost folder out, then global.
        Assert.Equal(["o"], c.TunnelsOf(deep));
        Assert.True(c.KillSwitchOf(deep));
        Assert.True(c.LeakOf(deep).BlockQuic);
        Assert.True(c.LeakOf(deep).BlockDot);
        c.Folders[1].Off = true;
        Assert.False(c.IsOn(deep));
        c.Folders[1].Off = null;
        // The list: Outer > Inner > deep, then the empty folder after one policy, then top.
        Assert.Equal(["F:Outer", "F:Inner", "P:1", "F:Empty", "P:2"], new PolicyTree(c).Shown().Select(x => x.Row).Select(r => r.IsFolder ? "F:" + r.Folder : "P:" + r.Policy));
        // A folder never goes into itself or a folder inside it.
        Assert.False(c.PutFolder("Outer", "Inner"));
        Assert.DoesNotContain("Inner", c.ParentChoices("Outer"));
        // Moving a policy into an empty folder.
        Assert.True(c.Step(ListRow.OfPolicy(2), -1));
        Assert.Equal("Empty", c.Policies.First(p => p.Id == 2).Folder);
        Assert.Null(c.Folders.First(f => f.Name == "Empty").At);
        // Removing Outer: what was in it moves up a level.
        c.RenameFolder("Outer", "");
        Assert.Null(c.Folders.First(f => f.Name == "Inner").Parent);
        c.RenameFolder("Inner", "Deep");
        Assert.Equal("Deep", c.Policies.First(p => p.Id == 1).Folder);
    }

    [Fact]
    public void TrayStates()
    {
        var now = DateTimeOffset.Now;
        Assert.Equal(TraySummary.State.NoHelper, new TraySummary(null, now).Now);
        Assert.True(new TraySummary(new HelperStatus { Stopped = true }, now).Dimmed);
        var ok = new TunnelStatus { Id = "t", Name = "tokyo", Type = "wireguard", Running = true, LastHandshake = now };
        var s = new HelperStatus { Tunnels = [ok] };
        var sum = new TraySummary(s, now);
        Assert.Equal(TraySummary.State.Routing, sum.Now);
        Assert.Equal("Snake: Routing\ntokyo (WireGuard): Connected", sum.Tip);
        ok.Error = TunnelStatus.RestartingError;
        Assert.Equal(TraySummary.State.Connecting, new TraySummary(s, now).Now);
        ok.Error = "no answer";
        Assert.Equal(TraySummary.State.Trouble, new TraySummary(s, now).Now);
        s.Home = new HomeStatus { State = HomeStatus.Home, Name = "Home router" };
        // Alone, the computer's own tunnels work at a saved router too.
        Assert.Equal(TraySummary.State.Trouble, new TraySummary(s, now).Now);
        s.Mode = Mode.Connected;
        Assert.Equal(TraySummary.State.AtHome, new TraySummary(s, now).Now);
        s.Paused = new PauseStatus();
        Assert.Equal(TraySummary.State.Paused, new TraySummary(s, now).Now);
        s.Tunnels = [.. Enumerable.Range(0, 9).Select(i => new TunnelStatus { Name = "tunnel number " + i, Type = "wireguard" })];
        Assert.True(new TraySummary(s, now).Tip.Length <= 127);
    }

    [Fact]
    public void ArrowsCrossFolderEdges()
    {
        ClientConfig Make() => new()
        {
            Policies =
            [
                new Policy { Id = 1, Name = "a" },
                new Policy { Id = 2, Name = "b", Folder = "Work" },
                new Policy { Id = 3, Name = "c", Folder = "Work" },
                new Policy { Id = 4, Name = "d" },
            ],
            Folders = [new Folder { Name = "Work" }],
        };
        string Shape(ClientConfig c) => string.Join(" ", c.Policies.Select(p => p.Id + (p.Folder is null ? "" : "W")));
        // Walked down through the folder: in at the top, through, out at the bottom.
        var c = Make();
        Assert.True(c.Step(ListRow.OfPolicy(1), 1));
        Assert.Equal("1W 2W 3W 4", Shape(c));
        Assert.True(c.Step(ListRow.OfPolicy(1), 1));
        Assert.True(c.Step(ListRow.OfPolicy(1), 1));
        Assert.Equal("2W 3W 1W 4", Shape(c));
        Assert.True(c.Step(ListRow.OfPolicy(1), 1));
        Assert.Equal("2W 3W 1 4", Shape(c));
        // Up out of the folder's top: just before the folder.
        Assert.True(c.Step(ListRow.OfPolicy(2), -1));
        Assert.Equal("2 3W 1 4", Shape(c));
        Assert.False(c.Step(ListRow.OfPolicy(2), -1));
        c = Make();
        Assert.True(c.Step(ListRow.OfPolicy(2), -1));
        Assert.Equal("1 2 3W 4", Shape(c));
        // A collapsed folder is passed in one step.
        c = Make();
        Assert.True(c.Step(ListRow.OfPolicy(4), -1, f => f == "Work"));
        Assert.Equal("1 4 2W 3W", Shape(c));
        Assert.True(c.Step(ListRow.OfPolicy(4), 1, f => f == "Work"));
        Assert.Equal("1 2W 3W 4", Shape(c));
    }

    [Fact]
    public void RuleTextRoundTrips()
    {
        var p = new Policy { Apps = [@"C:\Tools\a.exe", "children:name:pwsh"], ExcludeApps = ["name:curl"], Domains = ["example.org"], Asns = [13335], Cidrs = ["10.0.0.0/8"] };
        var apps = RulesText.Apps(p);
        var sites = RulesText.Sites(p);
        Assert.Equal("app:C:\\Tools\\a.exe\napp:children:name:pwsh\n!app:name:curl", apps);
        Assert.Equal("example.org\nasn:13335\ncidr:10.0.0.0/8", sites);
        var back = new Policy();
        Assert.Null(Rule.Apply(back, RulesText.Read(apps + "\n# a note\n", sites + "\n203.0.113.9 # one host\n")));
        Assert.Equal(p.Apps, back.Apps);
        Assert.Equal(p.ExcludeApps, back.ExcludeApps);
        Assert.Equal(p.Domains, back.Domains);
        Assert.Equal(p.Asns, back.Asns);
        Assert.Equal(["10.0.0.0/8", "203.0.113.9"], back.Cidrs);
    }

    [Fact]
    public void RuleOverSeveralLinesKeepsRepeats()
    {
        const string rule = "if:a.example\nthen:route:(\nb.example\n)\nelse:drop:(\nb.example\n)";
        var p = new Policy();
        Assert.Null(Rule.Apply(p, RulesText.Read("", rule)));
        Assert.Equal(rule.Split('\n'), p.Domains);
        Assert.Equal(rule, RulesText.Sites(p));
    }

    [Fact]
    public void HiddenRulesAreCounted()
    {
        Assert.Null(RulesText.HiddenNote("# a note\n", 0));
        Assert.Contains(": 2 rules \u00b7 1 rule list.", RulesText.HiddenNote("drop:ads.example\ncidr:192.168.1.0/24", 1));
    }

    [Fact]
    public void AppSitesRoundTrip()
    {
        var p = new Policy
        {
            Apps = [@"[tag=web;route=false]:C:\Tools\a.exe", "[Cc]url", "name:git"], ExcludeApps = ["name:curl"],
            Domains = ["app[tag=web]:youtube.com", @"app:(C:\a #1 (x86)\b.exe):192.0.2.1", "app[tag=web]:cidr:192.0.2.0/24", "example.org"],
        };
        var apps = RulesText.Apps(p);
        Assert.Equal("app[tag=web;route=false]:C:\\Tools\\a.exe\napp:[Cc]url\napp:name:git\n!app:name:curl", apps);
        var back = new Policy();
        Assert.Null(Rule.Apply(back, RulesText.Read(apps, RulesText.Sites(p))));
        Assert.Equal(p.Apps, back.Apps);
        Assert.Equal(p.ExcludeApps, back.ExcludeApps);
        Assert.Equal(p.Domains, back.Domains);
        Assert.Empty(back.Cidrs);
        Assert.Equal(0, RulesText.Local(apps, RulesText.ModeApps, null).Errors);
        Assert.Equal(0, RulesText.Local(RulesText.Sites(p), RulesText.ModeSites, null).Errors);
        Assert.Equal(1, RulesText.Local("!app[tag=a]:name:x", RulesText.ModeApps, null).Errors);
        // Half-written lines: the parts stay within the line.
        foreach (var mode in new[] { RulesText.ModeApps, RulesText.ModeSites })
            foreach (var full in new[] { " !app[tag=a]: children:name:x", "app:(name:x):y.com" })
                for (var n = 0; n <= full.Length; n++)
                    foreach (var part in RulesText.Local(full[..n], mode, n).Lines[0].Parts)
                        Assert.InRange(part.Start + part.Len, part.Start, n);
    }

    // A program's line in the Sites box covers the program, as in the
    // other apps; a site line for one program stays a site.
    [Fact]
    public void ProgramLinesInTheSitesBox()
    {
        var p = new Policy();
        Assert.Null(Rule.Apply(p, RulesText.Read("app:name:git", "example.com\nAPP: C:\\a #1\\b.exe\n!app:name:curl\napp[tag=a]:example.org\napp:(name:x):example.net")));
        Assert.Equal(["name:git", @"C:\a #1\b.exe"], p.Apps);
        Assert.Equal(["name:curl"], p.ExcludeApps);
        Assert.Equal(["example.com", "app[tag=a]:example.org", "app:(name:x):example.net"], p.Domains);
    }

    [Fact]
    public void LocalRuleCheck()
    {
        var r = RulesText.Local("asn:abc\nexample.org\nexample.org\napp:x", RulesText.ModeSites, null);
        Assert.Equal(1, r.Errors);
        Assert.Equal(2, r.Warnings);
        Assert.Contains(r.Lines[0].Parts, x => x.Kind == RulePart.Keyword && x.Start == 0 && x.Len == 4);
        Assert.Equal("Line 1 (Sites): A network number, such as asn:13335.", RulesText.FirstError(r, "Sites"));
        var apps = RulesText.Local("example.org", RulesText.ModeApps, null);
        Assert.Equal(1, apps.Errors);
        var c = RulesText.Local("app:fo", RulesText.ModeApps, 6).Completion!;
        Assert.Equal(4, c.Start);
        Assert.Contains(c.Items, i => i.Text == "folder:");
        Assert.Null(Json.Read<RulesCheck>("""{"lines":[{"line":1,"kind":"site","parts":[{"start":0,"len":11,"kind":"domain"}]}],"errors":0,"warnings":0}""").Completion);
    }

    [Fact]
    public void RestartingIsNotAFailure()
    {
        var t = Json.Read<TunnelStatus>("""{"id":"home","name":"Home","type":"wireguard","running":true,"error":"restarting","rx":0,"tx":0}""");
        Assert.Equal("Restarting", t.ShortState);
        Assert.True(t.Healthy);
        Assert.False(new HelperStatus { Tunnels = [t] }.Trouble);
    }

    [Fact]
    public void ErrorWording()
    {
        Assert.Equal("The tunnel is used", Format.Sentence("the tunnel is used"));
        Assert.Equal("\u201cA\u201d", Format.Quoted(["A"]));
        Assert.Equal("\u201cA\u201d, \u201cB\u201d and \u201cC\u201d", Format.Quoted(["A", "B", "C"]));
    }

    [Fact]
    public void ReadsPolicyWays()
    {
        var s = Json.Read<HelperStatus>("""{"version":"t","mode":"connected","interface":"Snake","tunnels":[],"stats":{},"policies":[{"id":1,"state":"router","router":"Home","router_policy":"Snakey Tunnel","text":"Connected through router \u201cHome\u201d to \u201cSnakey Tunnel\u201d"},{"id":2,"state":"off","text":"Off"}]}""");
        Assert.Equal("Snakey Tunnel", s.Policies![0].RouterPolicy);
        var c = new ClientConfig { Policies = [new Policy { Id = 1, Name = "A" }, new Policy { Id = 2, Name = "B" }, new Policy { Id = 3, Name = "C", Enabled = false }] };
        Assert.Equal("Connected through router \u201cHome\u201d to \u201cSnakey Tunnel\u201d", PolicyWays.Line(c.Policies[0], c, s, null));
        // Just switched on here: the helper has not said yet.
        Assert.Equal("Connecting", PolicyWays.Line(c.Policies[1], c, s, null));
        // Switched off here: off at once.
        Assert.Equal("Off", PolicyWays.Line(c.Policies[2], c, s, null));
        s.Paused = new PauseStatus();
        Assert.Equal("Paused", PolicyWays.Line(c.Policies[0], c, s, null));
        Assert.Null(PolicyWays.Line(c.Policies[0], c, null, null));
        var r = Json.Read<FlowRecord>("""{"time":"2026-12-16T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"router:X","straight":true,"way":"Connected straight to the server of \u201cX\u201d"}""");
        Assert.True(r.Straight);
        Assert.Equal("Connected straight to the server of \u201cX\u201d", PolicyWays.Went(r));
        Assert.Null(PolicyWays.Went(Json.Read<FlowRecord>("""{"time":"2026-12-16T08:00:00Z","network":"udp","dst":"1.1.1.1:53","via":"wg","lookup":true,"way":"x"}""")));
    }

    [Fact]
    public async Task DemoHasWays()
    {
        var d = new DemoHelper();
        var s = await d.StatusAsync();
        Assert.NotNull(s.Policies);
        Assert.Contains(s.Policies!, w => w.Text.StartsWith("Connected"));
        Assert.Contains(await d.RecordsAsync(), r => r.Straight == true);
    }

    [Fact]
    public void ReadsNoAnswer()
    {
        Assert.True(Json.Read<FlowRecord>("""{"time":"2026-12-16T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"router:Home","no_answer":true}""").HasNoAnswer);
        Assert.False(Json.Read<FlowRecord>("""{"time":"2026-12-16T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"direct"}""").HasNoAnswer);
    }

    [Fact]
    public void ReadsAnAbandonedAttempt()
    {
        var r = Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00Z","network":"tcp","dst":"[2001:db8::1]:443","via":"home","abandoned":true}""");
        Assert.True(r.IsAbandoned);
        Assert.False(Json.Read<FlowRecord>("""{"time":"2026-12-13T08:00:00Z","network":"tcp","dst":"1.1.1.1:443","via":"direct"}""").IsAbandoned);
    }

    [Fact]
    public void ReadsAPause()
    {
        var timed = Json.Read<HelperStatus>("""{"version":"x","paused":{"until":"2026-12-13T06:05:00Z"}}""");
        Assert.Equal(DateTimeOffset.Parse("2026-12-13T06:05:00Z"), timed.Paused?.Until);
        Assert.StartsWith("Paused until ", timed.Paused!.Text(DateTimeOffset.Parse("2026-12-13T06:00:00Z")));
        var open = Json.Read<HelperStatus>("""{"version":"x","paused":{}}""");
        Assert.Equal("Paused until resumed", open.Paused!.Text(DateTimeOffset.Now));
        Assert.Null(Json.Read<HelperStatus>("""{"version":"x"}""").Paused);
    }

    [Fact]
    public async Task DemoPausesAndResumes()
    {
        var h = new DemoHelper();
        Assert.NotNull((await h.PauseAsync(5)).Paused?.Until);
        Assert.NotNull((await h.StatusAsync()).Paused?.Until);
        Assert.Null((await h.PauseAsync(0)).Paused!.Until);
        Assert.Null((await h.ResumeAsync()).Paused);
    }

    [Fact]
    public void SnakeyProtocolPickerEditsTransports()
    {
        var t = new Tunnel { Type = TunnelType.Snakey, Conf = DemoHelper.SnakeyConf };
        Assert.Equal([SnakeyProtocol.Mamba, SnakeyProtocol.Viper, SnakeyProtocol.Boa], t.SnakeyProtocols());
        Assert.Null(t.PinnedSnakeyProtocol());
        Assert.True(t.SetSnakeyProtocol(SnakeyProtocol.Boa));
        Assert.Contains("\"transports\": [\n    \"ws\"\n  ]", t.Conf);
        Assert.Equal(SnakeyProtocol.Boa, t.PinnedSnakeyProtocol());
        Assert.True(t.SetSnakeyProtocol(null));
        Assert.DoesNotContain("transports", t.Conf);
        Assert.Equal("q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=", t.SnakeyMambaKey());
        Assert.False(t.SnakeyUsesBbr());
        Assert.True(t.SetSnakeyBbr(true));
        Assert.True(t.SnakeyUsesBbr());
        Assert.Equal(("laptop", "sha256:X1ya0H5jA9zXyW0Iq8mO1hYw3c9xT0bVf2nKp7rL4sE"), t.SnakeyDevice());
        Assert.NotNull(Snakey.CodeOf(t.SnakeyDevice()!.Value.name, t.SnakeyDevice()!.Value.pin, t.SnakeyMambaKey()));
        Assert.Contains("BEGIN CERTIFICATE-----\\n", t.Conf);
        // A snake name in transports reads too; WireGuard has none.
        Assert.Equal(SnakeyProtocol.Viper, new Tunnel { Type = TunnelType.Snakey, Conf = "{\"transports\":[\"viper\"]}" }.PinnedSnakeyProtocol());
        Assert.Empty(new Tunnel { Conf = "[Interface]" }.SnakeyProtocols());
    }

    [Fact]
    public void SnakeyCobraAndPassthrough()
    {
        var t = new Tunnel { Type = TunnelType.Snakey, Conf = "{\"mamba\":{\"addr\":\"a:1\",\"pub\":\"P\"},\"cobra\":{\"addr\":\"a:1\"},\"quic\":{\"addr\":\"a:2\"}}" };
        Assert.Equal([SnakeyProtocol.Mamba, SnakeyProtocol.Cobra, SnakeyProtocol.Viper], t.SnakeyProtocols());
        Assert.Equal(SnakeyProtocol.Cobra, Snakey.Parse("Cobra"));
        Assert.True(t.SetSnakeyProtocol(SnakeyProtocol.Cobra));
        Assert.Equal(SnakeyProtocol.Cobra, t.PinnedSnakeyProtocol());
        Assert.False(t.SnakeyPassthrough());
        Assert.True(t.SetSnakeyPassthrough(true));
        Assert.True(t.SnakeyPassthrough());
        Assert.True(t.SetSnakeyPassthrough(false));
        Assert.DoesNotContain("passthrough", t.Conf);
        // So does Krait alone, and it knows passthrough.
        var krait = new Tunnel { Type = TunnelType.Snakey, Conf = "{\"krait\":{\"meet\":\"https://m.example\",\"room\":\"r\",\"pub\":\"KP\"},\"transports\":[\"krait\"]}" };
        Assert.Equal(SnakeyProtocol.Krait, krait.PinnedSnakeyProtocol());
        Assert.Equal("KP", krait.SnakeyMambaKey());
        Assert.False(krait.SnakeyPassthrough());
        // Cobra alone keeps the shared Mamba key; Viper alone has no passthrough.
        Assert.Equal("CP", new Tunnel { Type = TunnelType.Snakey, Conf = "{\"cobra\":{\"addr\":\"a:1\",\"pub\":\"CP\"}}" }.SnakeyMambaKey());
        var viper = new Tunnel { Type = TunnelType.Snakey, Conf = "{\"quic\":{\"addr\":\"a:1\"}}" };
        Assert.Null(viper.SnakeyPassthrough());
        Assert.False(viper.SetSnakeyPassthrough(true));
    }

    /// Each profile keeps its own on/off per policy (snake-core
    /// config.On / validateProfiles).
    [Fact]
    public void ProfilesKeepTheirOwnSwitches()
    {
        var c = new ClientConfig
        {
            Policies = [new Policy { Id = 1, Name = "A" }, new Policy { Id = 2, Name = "B", Enabled = false }],
            Profiles = [new Profile { Id = 1, Name = "Home", Policies = [1, 2] }],
            DefaultProfile = 1,
        };
        // An older app's config: B was switched off, so it leaves Home.
        c.AdoptProfileSwitches();
        Assert.Equal([1], c.Profiles[0].Policies);
        Assert.True(c.ProfileSwitches);
        Assert.Contains("\"profile_switches\":true", Json.Write(c));
        // Adopted once: a later call keeps what the profile has.
        c.SetSwitch(2, true, 1);
        c.AdoptProfileSwitches();
        Assert.Equal([1, 2], c.Profiles[0].Policies);
        // The switch is the profile's, not the policy's own.
        Assert.True(c.SwitchOn(2, 1));
        Assert.False(c.Policies[1].Enabled);
        Assert.False(c.SwitchOn(2, null));
        c.SetSwitch(1, false, 1);
        Assert.False(c.IsOn(c.Policies[0], 1));
        Assert.True(c.Policies[0].Enabled);
        // A folder that is off turns it off in every profile.
        c.Folders = [new Folder { Name = "F", Off = true }];
        c.Policies[1].Folder = "F";
        Assert.False(c.IsOn(c.Policies[1], 1));
        // The running profile: the helper's word, else worked out here.
        Assert.Equal(1, c.ShownProfile(new HelperStatus()));
        Assert.Equal(1, c.ShownProfile(null));
        c.DefaultProfile = null;
        Assert.Null(c.ShownProfile(new HelperStatus()));
    }

    [Fact]
    public void ProfilesFollowTheHelpersRule()
    {
        var c = new ClientConfig
        {
            Policies = [new Policy { Id = 1 }, new Policy { Id = 2 }],
            Routers = [new RouterLink { Key = "home" }, new RouterLink { Key = "office" }],
            Profiles = [new Profile { Id = 1, Name = "Away", Policies = [2] }, new Profile { Id = 2, Name = "Home", Routers = ["home"], Policies = [1, 2] }],
            DefaultProfile = 1,
        };
        Assert.Equal(("Away", ProfileStatus.Default), (c.ProfileAt(null).profile?.Name, c.ProfileAt(null).why));
        Assert.Equal("Away", c.ProfileAt("office").profile?.Name);
        Assert.Equal(("Home", ProfileStatus.Router), (c.ProfileAt("home").profile?.Name, c.ProfileAt("home").why));
        c.ProfilePick = 1;
        Assert.Equal(("Away", ProfileStatus.Picked), (c.ProfileAt("home").profile?.Name, c.ProfileAt("home").why));
        // A router links to one profile: linking it elsewhere moves it.
        c.LinkRouter("home", 1);
        Assert.Equal(["home"], c.Profiles[0].Routers);
        Assert.Null(c.Profiles[1].Routers);
        c.SetProfilesOf(1, [1]);
        Assert.Equal([2, 1], c.Profiles[0].Policies);
        Assert.Equal([2], c.Profiles[1].Policies);
        c.RemoveProfile(1);
        Assert.Null(c.ProfilePick);
        Assert.Null(c.DefaultProfile);
        Assert.Null(new ClientConfig().ProfileAt(null).profile);
        Assert.Contains("\"profiles\":[{\"id\":2", Json.Write(c));
    }

    [Theory]
    [InlineData("wgc1", "WireGuard")]
    [InlineData("wgx12", "WireGuard")]
    [InlineData("ovpnc5", "OpenVPN")]
    [InlineData("ovx1", "OpenVPN")]
    [InlineData("skx2", "Snakey")]
    public void RouterTunnelsShowTheirType(string id, string type)
    {
        Assert.Equal($"Osaka ({type})", TunnelType.RouterLabel(id, "Osaka"));
        Assert.Equal($"{id} ({type})", TunnelType.RouterLabel(id, null));
        // What this app does not know is not guessed.
        Assert.Equal("Osaka", TunnelType.RouterLabel("new1", "Osaka"));
    }

    [Fact]
    public void PickedRouterTunnel()
    {
        var pl = Json.Read<Place>("""{"action":"router_policy","router_policy":"Tokyo","router_tunnel":"wgc3"}""");
        Assert.Equal("wgc3", pl.RouterTunnel);
        Assert.Contains("\"router_tunnel\":\"wgc3\"", Json.Write(pl));
        var s = Json.Read<HelperStatus>("""{"version":"t","mode":"connected","interface":"Snake","tunnels":[],"stats":{},"home":{"state":"home","policies":[{"id":4,"name":"Tokyo","choices":[{"id":9,"tunnel":"wgc3","name":"Osaka","active":"wgc3"},{"id":10,"tunnel":"wgc4","active":"wgc3"}]},{"id":5,"name":"Old"}]}}""");
        Assert.Equal(["Osaka (WireGuard)", "wgc4 (WireGuard)"], s.Home!.Policies[0].Choices.Select(c => c.Label));
        Assert.Equal([true, false], s.Home.Policies[0].Choices.Select(c => c.Usable));
        Assert.Empty(s.Home.Policies[1].Choices);
    }

    [Fact]
    public void WatchesRoutersAsTheHelperDoes()
    {
        Assert.False(new ClientConfig().WatchesRouters);
        Assert.True(new ClientConfig { Mode = Mode.Connected }.WatchesRouters);
        Assert.True(new ClientConfig { Policies = [new Policy { Kind = PolicyKind.Via }] }.WatchesRouters);
        Assert.False(new ClientConfig { Profiles = [new Profile()] }.WatchesRouters);
        var c = new ClientConfig { Profiles = [new Profile { Routers = ["key"] }] };
        Assert.True(c.WatchesRouters);
        Assert.DoesNotContain("atches", Json.Write(c));
        // Alone: its policies can be chosen only after they were seen.
        Assert.True(new ClientConfig { Routers = [new RouterLink { Key = "key" }] }.WatchesRouters);
    }

    [Fact]
    public void RouterPoliciesAreKnownAwayToo()
    {
        var s = Json.Read<HelperStatus>("""
            {"home":{"state":"home","key":"here","policies":[{"id":1,"name":"Live"}]},"router_policies":{"here":["Old"],"office":["Guests"],"silent":[]}}
            """)!;
        // On its network the live list wins; elsewhere the last one.
        Assert.Equal(["Live"], s.Offered("here", null));
        Assert.Equal(["Guests"], s.Offered("office", new RouterLink { Key = "office", Offered = ["Noted"] }));
        // It offers none, which is not the same as not seen yet.
        Assert.Empty(s.Offered("silent", null)!);
        Assert.Null(s.Offered("new", null));
        Assert.Equal(["Noted"], new HelperStatus().Offered("office", new RouterLink { Key = "office", Offered = ["Noted"] }));
    }

    [Fact]
    public void SitesByServerName()
    {
        Assert.Contains("\"sniff_sni\":true", Json.Write(new ClientConfig { SniffSni = true }));
        Assert.DoesNotContain("sniff", Json.Write(new ClientConfig()));
        Assert.True(Json.Read<ClientConfig>("""{"sniff_sni":true}""").SniffSni);
    }

    [Fact]
    public void CallsAreInherited()
    {
        Assert.True(new Leak().Over(new Leak { WebRtc = true }).WebRtc);
        Assert.False(new Leak { WebRtc = false }.Over(new Leak { WebRtc = true }).WebRtc);
        Assert.False(new Leak { WebRtc = false }.IsEmpty);
        Assert.True(new ClientConfig().NewPolicy().Leak!.WebRtc);
    }

    [Fact]
    public void TheFastestTunnelFirst()
    {
        var p = new Policy { UseFirst = "latency" };
        Assert.Contains("\"selection\":\"latency\"", Json.Write(p));
        p.UseFirst = "speed";
        Assert.Equal("speed", Json.Read<Policy>(Json.Write(p)).UseFirst);
        p.UseFirst = "";
        Assert.DoesNotContain("selection", Json.Write(p));
        p.Selection = "priority";
        p.UseFirst = "";
        Assert.Equal("priority", p.Selection); // nothing was changed
    }

    [Fact]
    public void BlockedConnectionsStaySilent()
    {
        var p = new Policy { Pretends = true };
        Assert.Contains("\"drop_mode\":\"pretend\"", Json.Write(p));
        p.Pretends = false;
        Assert.DoesNotContain("retend", Json.Write(p));
        p = Json.Read<Policy>("""{"id":1,"drop_mode":"reject"}""");
        Assert.False(p.Pretends);
        p.Pretends = false;
        Assert.Equal("reject", p.DropMode);
    }

    [Fact]
    public void WhatAnOlderHelperWouldDrop()
    {
        var st = Json.Read<HelperStatus>("""{"version":"1","features":["own_dns"]}""");
        Assert.True(st.Knows("own_dns"));
        Assert.False(st.Knows("webrtc"));
        Assert.False(Json.Read<HelperStatus>("""{"version":"1","features":null}""").Knows("own_dns"));
    }
}
