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
