using SnakeKit;
using Xunit;

public class FollowTests
{
    private static ClientConfig Config() => Json.Read<ClientConfig>("""
        {"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],
         "policies":[{"id":1,"name":"P","enabled":true,"folder":"F","all_traffic":true,"all_traffic_rules":true,"lists":["L"],"via":"k","action":"via","via_fallback":"block","from":{"router":"k","id":7,"later":1}},
                     {"id":2,"name":"Mine","enabled":true,"domains":["a.example"]}],
         "profiles":[{"id":1,"name":"Own","policies":[1,2]},{"id":2,"name":"Flat","policies":[1],"from":{"router":"k"}}],"default_profile":2,"profile_switches":true,
         "rule_lists":[{"name":"L","domains":["v.example"],"from":{"router":"k","name":"Video"}},{"name":"Own"}]}
        """);

    [Fact]
    public void ARouterSaysSo()
    {
        Assert.True(Json.Read<HelperStatus>("""{"version":"v2.1.0","router":true}""").Router);
        Assert.False(Json.Read<HelperStatus>("""{"version":"1"}""").Router);
    }

    [Fact]
    public void TheHelpersAnswersAreRead()
    {
        var s = Json.Read<HelperStatus>("""
            {"version":"1","features":["follow_router"],"follows":[
             {"router":"k","profile":3,"state":"ok","problem":"p","may_edit":true,"checked":"2026-12-23T18:04:05.123456789+08:00"},
             {"router":"l","state":"waiting"}]}
            """);
        var f = s.FollowOf("k")!;
        Assert.True(f is { MayEdit: true, Profile: 3, Checked: not null, Changed: null });
        Assert.True(s.FollowOf("l")!.IsWaiting);
        Assert.True(s.MayEdit(Config().Policies[0]));
        Assert.False(s.MayEdit(Config().Policies[1]));
        Assert.Empty(Json.Read<HelperStatus>("""{"version":"1","follows":null}""").Follows);
        var info = Json.Read<FollowInfo>("""
            {"name":"PC","code":"AB","follows":[{"router":"k","others":2,"tunnels":[{"id":"wgc1","name":"Tokyo","choice":"","now":"/via"},{"id":"wgc2","name":"W","choice":"/block","now":"/block"}],
             "policies":[{"id":1,"notes":["n"],"kill_forced":true}]},{"router":"l","tunnels":null,"policies":null}]}
            """);
        Assert.True(info.NotesOf(1)!.KillForced);
        Assert.Equal(new Dictionary<string, string> { ["wgc2"] = FollowDetail.Block }, info.Of("k")!.Choices);
        Assert.Empty(info.Of("l")!.Tunnels);
    }

    /// What the helper marks as the router's is kept in a save.
    [Fact]
    public void TheMarksAreKept()
    {
        var c = Config();
        var again = c.Copy();
        Assert.Equal(7, again.Policies[0].From!.Id);
        Assert.True(again.Policies[0].AllTrafficRules);
        Assert.Contains("later", again.Policies[0].From!.Extra!.Keys);
        Assert.Equal("Video", again.RuleLists[0].From!.Name);
        Assert.Null(again.Policies[1].From);
        Assert.True(again.Holds(c));
        c.StopFollowing("k", remove: false);
        Assert.False(again.Holds(c));
    }

    [Fact]
    public void AskingShowsAtOnce()
    {
        var s = new HelperStatus();
        s.AskToFollow("k");
        Assert.True(s.FollowOf("k")!.IsWaiting);
        s.NotFollowing("k");
        Assert.Empty(s.Follows);
    }

    [Fact]
    public void FollowingEnds()
    {
        var kept = Config();
        kept.StopFollowing("k", remove: false);
        Assert.Equal([1, 2], kept.Policies.Select(p => p.Id));
        Assert.True(kept.Policies.All(p => p.From is null) && kept.Profiles.All(p => p.From is null) && kept.RuleLists.All(l => l.From is null));
        var gone = Config();
        gone.StopFollowing("k", remove: true);
        Assert.Equal([2], gone.Policies.Select(p => p.Id));
        Assert.Equal([2], Assert.Single(gone.Profiles).Policies);
        Assert.Null(gone.DefaultProfile);
        Assert.Equal("Own", Assert.Single(gone.RuleLists).Name);
    }

    /// Its policies stay as the person's own, and none that went through it
    /// goes out directly.
    [Fact]
    public void AForgottenRouterIsNotFollowed()
    {
        var c = Config();
        c.ForgetRouter("k");
        Assert.Null(c.Policies[0].From);
        Assert.Equal(PolicyKind.Block, c.Policies[0].Kind);
    }

    [Fact]
    public void OnlyTheRoutersPartCounts()
    {
        var c = Config();
        var p = c.Policies[0].Copy();
        (p.Enabled, p.Folder) = (false, null);
        Assert.True(p.SameOnRouter(c.Policies[0]));
        p.Domains = ["b.example"];
        Assert.False(p.SameOnRouter(c.Policies[0]));
        c.PutFollowed(p);
        Assert.Equal("F", c.Policies[0].Folder);
        Assert.True(c.Policies[0].Enabled);
        Assert.Equal(["b.example"], c.Policies[0].Domains);
    }

    [Fact]
    public void OnlyWhatWasEditedIsSavedHere()
    {
        var c = Config();
        var opened = c.Policies[0].Copy();
        // Meanwhile the router changed its rules, and the switch was used.
        c.Policies[0].Domains.Add("new.example");
        c.Policies[0].Enabled = !opened.Enabled;
        var own = opened.Copy();
        own.Folder = "Mine";
        // Another app put it in a profile that the editor left alone.
        c.Profiles = [new Profile { Id = 1, Name = "A", Policies = [opened.Id] }, new Profile { Id = 2, Name = "B" }, new Profile { Id = 3, Name = "C", Policies = [opened.Id] }];
        c.SaveOwn(own, opened, [2], [3]);
        Assert.Equal([1, 2], c.Profiles.Where(x => x.Policies.Contains(opened.Id)).Select(x => x.Id));
        var p = c.Policies.Find(x => x.Id == opened.Id)!;
        Assert.Equal("Mine", p.Folder);
        Assert.Equal(!opened.Enabled, p.Enabled);
        Assert.Equal("new.example", p.Domains[^1]);
    }

    /// The router's folder holds its policies and nothing else, and moves as a whole.
    [Fact]
    public void TheFolderIsTheRouters()
    {
        ClientConfig New() => Json.Read<ClientConfig>("""
            {"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],
             "folders":[{"name":"Flat","from":{"router":"k"}},{"name":"Mine"}],
             "policies":[{"id":1,"name":"A","folder":"Flat","from":{"router":"k","id":7}},{"id":2,"name":"B","folder":"Flat","from":{"router":"k","id":8}},{"id":3,"name":"C"}]}
            """);
        var c = New();
        Assert.Contains("\"from\":{\"router\":\"k\"}", Json.Write(c.Folders[0]));
        Assert.Equal("k", c.FollowedRouter("Flat")!.Key);
        Assert.Null(c.FollowedRouter("Mine"));
        Assert.Equal(["Mine"], c.OpenFolders());
        Assert.Equal(["Mine"], c.ParentChoices(null));
        var b = ListRow.OfPolicy(2);
        Assert.False(c.CanStep(b, -1) || c.CanStep(b, 1) || c.Move(b, null, 0) || c.Move(ListRow.OfPolicy(3), "Flat", 0) || c.PutFolder("Mine", "Flat"));
        // One up goes from behind the folder to in front of it.
        Assert.True(c.Step(ListRow.OfPolicy(3), -1));
        Assert.Equal([3, 1, 2], c.Policies.Select(p => p.Id));
        Assert.Null(c.Policies[0].Folder);
        Assert.True(c.Step(ListRow.OfPolicy(3), 1));
        Assert.Equal([1, 2, 3], c.Policies.Select(p => p.Id));
        // A drag finds no place in it, and none between its rows.
        var t = new PolicyTree(c);
        var boxes = t.Shown().Select((r, n) => new RowBox(r.Row, r.Depth, n * 10, n * 10 + 10)).ToList();
        for (var y = -5.0; y < 60; y++)
        {
            Assert.Null(t.Plan(b, boxes, y));
            Assert.NotEqual("Flat", t.Plan(ListRow.OfPolicy(3), boxes, y)?.Folder);
        }
        Assert.Null(t.Plan(ListRow.OfPolicy(3), boxes, 20));
        Assert.True(c.PutFolder("Flat", "Mine"));
        var kept = New();
        kept.StopFollowing("k", remove: false);
        Assert.True(kept.Folders.Count == 2 && kept.Folders.All(f => f.From is null));
        var gone = New();
        gone.StopFollowing("k", remove: true);
        Assert.Equal("Mine", Assert.Single(gone.Folders).Name);
    }

    [Fact]
    public void APolicyBecomesTheirOwn()
    {
        ClientConfig New() => Json.Read<ClientConfig>("""
            {"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],"profile_switches":true,
             "folders":[{"name":"Flat","parent":"Out","from":{"router":"k"}},{"name":"Out"}],
             "rule_lists":[{"name":"L","domains":["v.example"],"from":{"router":"k","name":"V"}}],
             "policies":[{"id":9,"name":"Mine"},{"id":1,"name":"A","folder":"Flat","from":{"router":"k","id":7}},
                         {"id":2,"name":"B","enabled":true,"folder":"Flat","lists":["L"],"from":{"router":"k","id":8}},{"id":3,"name":"C","folder":"Flat","from":{"router":"k","id":9}}],
             "profiles":[{"id":1,"name":"Flat","policies":[1,2,3],"from":{"router":"k"}}]}
            """);
        ClientConfig Made(int id, bool keep, Action<ClientConfig>? first = null)
        {
            var c = New();
            first?.Invoke(c);
            c.MakeOwn(id, keep);
            return c;
        }
        var one = Made(2, false);
        Assert.Equal([9, 2, 1, 3], one.Policies.Select(p => p.Id));
        Assert.True(one.Policies[1] is { Folder: "Out", From: null, Enabled: true, Lists: ["L 2"] });
        Assert.Equal(["L 2"], one.RuleLists.Select(l => l.Name));
        Assert.Equal([1, 2, 3], one.Profiles[0].Policies);
        Assert.Equal([9, 1, 2, 3], Made(1, false).Policies.Select(p => p.Id));
        Assert.Equal([9, 1, 2, 3], Made(3, false).Policies.Select(p => p.Id));
        var two = Made(2, true);
        Assert.Equal([9, 10, 1, 2, 3], two.Policies.Select(p => p.Id));
        Assert.Equal([1, 10, 3], two.Profiles[0].Policies);
        Assert.Equal(["L", "L 2"], two.RuleLists.Select(l => l.Name));
        Assert.True(two.Policies[1].Enabled && !two.Policies[3].Enabled);
        // One for all traffic goes behind them, but the first stays the first.
        void All(ClientConfig c) => c.Policies.ForEach(p => p.AllTraffic = true);
        Assert.Equal([9, 1, 3, 2], Made(2, false, All).Policies.Select(p => p.Id));
        Assert.Equal([9, 1, 2, 3], Made(1, false, All).Policies.Select(p => p.Id));
        // The router's list that one of theirs uses too stays, as theirs.
        var shared = Made(2, false, c => c.Policies[0].Lists = ["L"]);
        Assert.Equal(["L", "L 2"], shared.RuleLists.Select(l => l.Name));
        Assert.All(shared.RuleLists, l => Assert.Null(l.From));
        // From a folder that is off nothing comes on.
        var off = Made(2, false, c => c.Folders[0].Off = true);
        Assert.Equal([1, 3], off.Profiles[0].Policies);
        Assert.False(off.Policies[1].Enabled);
        Assert.Equal(Json.Write(New()), Json.Write(Made(9, false)));
    }

    /// A router's extension stays its own: a policy that becomes the person's
    /// asks a copy.
    [Fact]
    public void ExtensionsOfARouter()
    {
        ClientConfig New(Action<ClientConfig>? first = null)
        {
            var c = Json.Read<ClientConfig>("""
                {"version":1,"mode":"isolated","routers":[{"key":"k","name":"Flat"}],
                 "extensions":[{"name":"Guard-2","code":"x","from":{"router":"k","name":"Guard","new":1}},{"name":"Guard","code":"mine"}],
                 "policies":[{"id":9,"name":"Mine"},{"id":2,"name":"B","domains":["Extension[onfail=block]:guard-2;is:yes # why","extension:Guard-22","a.example"],"from":{"router":"k","id":8}}]}
                """);
            first?.Invoke(c);
            return c;
        }
        static IEnumerable<string> Names(ClientConfig c) => c.Extensions.Select(x => x.Name);
        void Asks(ClientConfig c) => c.Policies.Find(p => p.Id == 9)!.Domains = ["extension:Guard-2"];
        var c = New();
        Assert.True(c.Extensions[0].From is { Router: "k", Name: "Guard", Extra.Count: 1 });
        Assert.Contains("\"new\":1", Json.Write(c));
        c.MakeOwn(2, true);
        Assert.Equal(["Extension[onfail=block]:Guard-3;is:yes # why", "extension:Guard-22", "a.example"], c.Policies.Find(p => p.Id == 10)!.Domains);
        Assert.Equal(["Guard-2", "Guard", "Guard-3"], Names(c));
        Assert.True(c.Extensions[0].From is not null && c.Extensions[2] is { From: null, Code: "x" });
        // The router's goes when nothing asks it, or is the person's when a
        // policy of theirs does.
        c = New();
        c.MakeOwn(2, false);
        Assert.Equal(["Guard", "Guard-3"], Names(c));
        c = New(Asks);
        c.MakeOwn(2, false);
        Assert.Equal(["Guard-2", "Guard", "Guard-3"], Names(c));
        Assert.All(c.Extensions, x => Assert.Null(x.From));
        // One of the person's with the same code is used.
        c = New(c => c.Extensions.Add(new() { Name = "same", Code = "x" }));
        c.MakeOwn(2, false);
        Assert.Equal("Extension[onfail=block]:same;is:yes # why", c.Policies.Find(p => p.Id == 2)!.Domains[0]);
        Assert.Equal(["Guard", "same"], Names(c));
        // Following ends.
        c = New();
        c.StopFollowing("k", remove: false);
        Assert.All(c.Extensions, x => Assert.Null(x.From));
        c = New();
        c.StopFollowing("k", remove: true);
        Assert.Equal(["Guard"], Names(c));
        c = New(Asks);
        c.StopFollowing("k", remove: true);
        Assert.True(c.Extensions.Count == 2 && c.Extensions.All(x => x.From is null));
    }

    /// The sample router allows it after a while; its policy is changed there.
    [Fact]
    public async Task TheSampleRouterIsFollowed()
    {
        var helper = new DemoHelper();
        var key = (await helper.ConfigAsync()).Routers[0].Key;
        Assert.True((await helper.FollowAsync(key, "PC")).FollowOf(key)!.IsWaiting);
        Assert.Equal("4F7K-92QD", (await helper.FollowingAsync()).Code);
        await helper.StopFollowingAsync(key, remove: true);
        Assert.Empty((await helper.StatusAsync()).Follows);
    }
}
