using System.Text.Json.Nodes;
using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

/// The same cases as mac/Tests/SnakeKitTests/ExitsTests.swift.
public class ExitsTests
{
    private static ClientConfig Config() => new()
    {
        UseExits = true,
        Tunnels = [new() { Id = "a", Name = "A" }, new() { Id = "b", Name = "B" }],
        Routers = [new() { Key = "R", Name = "Flat", Tunnel = "b" }],
        Exits =
        [
            new() { Id = "e1", Name = "One", Tunnels = ["a"], KillSwitch = true },
            new() { Id = "e2", Name = "Flat", Kind = ExitKind.Router, Router = "R", RouterPolicy = "Apps" },
        ],
        Policies = [new() { Id = 1, Name = "P", Exit = "e1" }, new() { Id = 2, Name = "Q", Exit = Exit.BlockId }],
        Profiles = [new() { Id = 1, Name = "Home", Routers = ["R"], Policies = [1, 2], Exits = new() { [1] = "e2" } }, new() { Id = 2, Name = "Away" }],
    };

    private static string Ids(IEnumerable<Exit> exits) => string.Join(" ", exits.Select(e => e.Id));

    [Fact]
    public void ReadsAndWrites()
    {
        var sent = JsonNode.Parse(Json.Write(Config().Sent()))!;
        Assert.True((bool)sent["exits_known"]! && (bool)sent["use_exits"]!);
        Assert.Equal("e2", (string)sent["profiles"]![0]!["exits"]!["1"]!);
        Assert.Equal("router", (string)sent["exits"]![1]!["kind"]!);
        Assert.Null(sent["exits"]![0]!["kind"]);
        Assert.Null(new ClientConfig().Sent().ExitsKnown);
        // A setting not known here stays.
        var newer = Json.Read<ClientConfig>("""{"version":1,"exits":[{"id":"e1","name":"One","kind":"other","new":1,"missing":[{"kind":"tunnel","id":"x","name":"B","type":"own"}]}]}""");
        Assert.Equal(ExitKind.Tunnels, newer.Exits[0].Kind);
        var e = JsonNode.Parse(Json.Write(newer))!["exits"]![0]!;
        Assert.Equal((1, "other", "x"), ((int)e["new"]!, (string)e["kind"]!, (string)e["missing"]![0]!["id"]!));
    }

    [Fact]
    public void GoesByTheProfilesExit()
    {
        var c = Config();
        var p = c.Policies[0];
        Assert.Equal(["e1", "e2", "e1"], new int?[] { null, 1, 2 }.Select(x => c.ExitIdOf(p, x)));
        var away = c.Effective(p, 2);
        Assert.Equal(["a"], away.Tunnels);
        Assert.True(away.KillSwitch);
        var home = c.Effective(p, 1);
        Assert.Equal(PolicyKind.Via, home.Kind);
        Assert.Equal((Words.RouterPolicy, "Apps"), (home.AtRouters!["R"].Action, home.AtRouters["R"].RouterPolicy));
        p.From = new Origin { Router = "R" };
        Assert.Equal("", c.ExitIdOf(p, 1));
    }

    [Fact]
    public void ChoosesATunnelOrRouterAlone()
    {
        var c = Config();
        c.SetWay(Exit.OnlyTunnel("a"), 2, null);
        c.SetWay(Exit.OnlyTunnel("b"), 1, 2);
        c.SetWay(Exit.OnlyRouter("R"), 2, 1);
        Assert.Equal(["a"], c.ExitOf(c.Policies[1].Exit)!.Tunnels);
        c.SettleExits();
        Assert.Equal("e1", c.Policies[1].Exit);
        Assert.Equal(4, c.Exits.Count);
        Assert.True(c.Exits[^1].KillSwitch);
        Assert.Equal(["b"], c.ExitOf(c.ExitIdOf(c.Policies[0], 2))!.Tunnels);
        // "Flat" leads to one of the router's policies, so this is another.
        Assert.Equal("Flat 2", c.ExitOf(c.ExitIdOf(c.Policies[1], 1))!.Name);
        var settled = Json.Write(c);
        c.SettleExits();
        Assert.Equal(settled, Json.Write(c));
    }

    [Fact]
    public void ProfilesSayOnlyWhatIsOther()
    {
        var c = Config();
        c.SetWay("e1", 1, 1);
        Assert.Null(c.Profiles[0].Exits);
        c = Config();
        c.RemoveExit("e2", "e1");
        Assert.Null(c.Profiles[0].Exits);
        Assert.Equal("e1", Ids(c.Exits));
        c = Config();
        c.RemovePolicy(1);
        Assert.Null(c.Profiles[0].Exits);
        Assert.Equal([2], c.Profiles[0].Policies);
        c = Config();
        c.SetWay(null, 1, 1);
        Assert.Equal([2], c.Profiles[0].Policies);
    }

    [Fact]
    public void RemovesATunnel()
    {
        var c = Config();
        Assert.Equal("e1", Ids(c.ExitsKeeping("a")));
        Assert.Equal("e2", Ids(c.ExitsKeeping("b")));
        Assert.Equal(["Flat"], c.UsersOf("b"));
        c.PutExit(new() { Id = "e3", Name = " Spare ", Tunnels = ["b"] });
        Assert.Equal("Spare", c.Exits[2].Name);
        Assert.Equal("e2", Ids(c.ExitsKeeping("b")));
        c.RemoveTunnel("b");
        Assert.Equal("e1 e2", Ids(c.Exits));
    }

    [Fact]
    public void ForgetsARouter()
    {
        static ClientConfig Gone(Action<Exit> change)
        {
            var c = Config();
            change(c.Exits[1]);
            c.ForgetRouter("R");
            return c;
        }
        var direct = Gone(_ => { });
        Assert.Equal(("e1", Exit.DirectId), (Ids(direct.Exits), direct.ExitIdOf(direct.Policies[0], 1)));
        var blocked = Gone(e => e.Fallback = Words.FallbackBlock);
        Assert.Equal(Exit.BlockId, blocked.ExitIdOf(blocked.Policies[0], 1));
        var tunnels = Gone(e => e.Tunnels = ["a"]);
        Assert.Equal((ExitKind.Tunnels, null, "e2"), (tunnels.Exits[1].Kind, tunnels.Exits[1].Router, tunnels.ExitIdOf(tunnels.Policies[0], 1)));
    }

    [Fact]
    public void SavedByTheHelperInItsWay()
    {
        // It writes the older settings by the exits.
        var has = Config();
        has.Policies[0].Tunnels = ["a"];
        has.Policies[1].Action = Words.Block;
        Assert.True(has.Holds(Config()));
        Assert.True(has.Holds(Config().Sent()));
        has.Exits[0].KillSwitch = false;
        Assert.False(has.Holds(Config()));
    }

    /// Blocked for want of a way, it opens only when it has one.
    [Fact]
    public void BlockedStaysBlocked()
    {
        var c = Config();
        c.Routers[0].Tunnel = null;
        c.Exits[1].Missing.Add(new() { Kind = Missing.Choice });
        var e = c.Exits[1].Copy();
        c.PutExit(e);
        Assert.True(c.Exits[1].Missing.Count == 1 && c.Exits[1].Holds);
        Assert.EndsWith("else blocked", c.Detail(c.Exits[1], "this PC"));
        var gone = c.Copy();
        gone.ForgetRouter("R");
        Assert.Equal(Exit.BlockId, gone.ExitIdOf(gone.Policies[0], 1));
        c.Routers[0].Tunnel = "b";
        c.PutExit(e);
        Assert.Empty(c.Exits[1].Missing);
        // One with a tunnel left keeps to that.
        c.Exits[1].Tunnels = ["a"];
        c.Exits[1].Missing.Add(new() { Kind = Missing.Tunnel, Name = "X" });
        c.ForgetRouter("R");
        Assert.True(c.Exits[1].Kind == ExitKind.Tunnels && c.Exits[1].Holds && !c.Exits[1].KillSwitch);
    }

    /// "Block" without the router is a kill switch, also on the router's own network.
    [Fact]
    public void BlocksOnTheRoutersNetworkToo()
    {
        var c = Config();
        var e = c.Exits[1].Copy();
        (e.KillSwitch, e.Fallback) = (false, Words.FallbackBlock);
        Assert.True(e.Give(c.Policies[0]).KillSwitch);
        c.PutExit(e);
        Assert.True(c.Exits[1].KillSwitch);
        // Not of a router any more.
        (e.Kind, e.Tunnels) = (ExitKind.Tunnels, ["a"]);
        e.Missing.Add(new() { Kind = Missing.Router, Name = "Q" });
        c.PutExit(e);
        Assert.True(c.Exits[1].Missing.Count == 0 && !c.Exits[1].KillSwitch && c.Exits[1].Router is null);
    }

    [Fact]
    public void AProfileKeepsWhatWasMadeMeanwhile()
    {
        var c = Config();
        c.UseExits = true;
        (c.Profiles[0].Routers, c.Profiles[1].Routers) = (["R"], ["S"]);
        var old = c.Copy().Profiles[0];
        old.Exits = null;
        Assert.Equal(["S"], c.TakeMade(old, ["R", "S"]));
        Assert.Equal("e2", old.Exits![1]);
        // One linked in the editor moves here.
        Assert.Empty(c.TakeMade(old, ["R"]));
        (c.UseExits, old.Exits) = (null, null);
        Assert.Empty(c.TakeMade(old, ["R", "S"]));
        Assert.Null(old.Exits);
    }

    [Fact]
    public void AnEditorKeepsWhatWasMadeMeanwhile()
    {
        var c = Config();
        var before = c.Copy();
        before.Profiles.RemoveAt(0);
        var old = before.Policies[0];
        (old.Exit, old.Name) = (null, "New name");
        var way = before.WaysOf(1);
        c.Put(old.Copy(), way);
        Assert.Equal(("New name", "e1"), (c.Policies[0].Name, c.Policies[0].Exit));
        Assert.Equal(Json.Write(Config().Profiles), Json.Write(c.Profiles));
        // Chosen in the editor, it counts; the new profile stays.
        old.Exit = Exit.BlockId;
        c.Put(old.Copy(), way);
        Assert.Equal(Exit.BlockId, c.Policies[0].Exit);
        Assert.Equal(Json.Write(Config().Profiles), Json.Write(c.Profiles));
        // In a profile that came meanwhile it goes on as it went, or as the
        // person said there.
        foreach (var chosen in new[] { false, true })
        {
            c = Config();
            var own = c.WaysOf(1);
            c.Profiles.Add(new() { Id = 9, Name = "New", Policies = [1] });
            var p = c.Policies[0].Copy();
            if (chosen) own.Choose(Exit.BlockId, p, 9);
            else p.Exit = Exit.DirectId;
            c.Put(p, own);
            Assert.Equal(chosen ? Exit.BlockId : "e1", c.ExitIdOf(c.Policies[0], 9));
            // Nothing is left over without a change.
            c.Put(c.Policies[0].Copy(), c.WaysOf(1));
            Assert.Equal(chosen ? Exit.BlockId : "e1", c.Profiles[^1].Exits![1]);
        }
    }

    [Fact]
    public void MakingExitsIsOneSave()
    {
        var sent = Config();
        sent.Exits = [];
        sent.Profiles[0].Exits = null;
        foreach (var p in sent.Policies) p.Exit = null;
        var has = Config();
        has.Profiles.Add(new() { Id = 3, Name = "Router" });
        has.DefaultProfile = 3;
        Assert.True(has.Holds(sent));
        has.Policies[0].Name = "Else";
        Assert.False(has.Holds(sent));
    }

    [Fact]
    public void NewPolicies()
    {
        var c = Config();
        Assert.Equal("e1", c.NewPolicy().Exit);
        // One that lets traffic out without its tunnel is not the usual one.
        c.Exits[0].KillSwitch = false;
        Assert.Equal("tunnel:b", c.NewPolicy().Exit);
        c.Exits = [];
        Assert.Equal("tunnel:a", c.NewPolicy().Exit);
        c.Tunnels = [];
        Assert.Equal("router:R", c.NewPolicy().Exit);
        c.Routers = [];
        Assert.Null(c.NewPolicy().Exit);
        Assert.Null(new ClientConfig { Tunnels = [new() { Id = "a" }] }.NewPolicy().Exit);
    }

    [Fact]
    public void ExitsInTheEditor()
    {
        var c = new ClientConfig
        {
            Policies = [new() { Id = 1, Name = "a", Exit = "e1" }],
            Profiles = [new() { Id = 1, Name = "Home", Policies = [1], Exits = new() { [1] = "e2" } }, new() { Id = 2, Name = "Away", Policies = [1] }],
        };
        var p = c.Policies[0];
        var way = c.WaysOf(1);
        Assert.Equal(("", "e2", "e1"), (way.Single(p), way.Exit(p, 1), way.Exit(p, 2)));
        // Its own exit is only for while no profile runs: the others stay.
        way.Choose("e3", p, null);
        Assert.Equal(("e3", "e2", "e1"), (p.Exit, way.Exit(p, 1), way.Exit(p, 2)));
        way.Switch(false, p, 1);
        c.SetWays(way, 1);
        Assert.Empty(c.Profiles[0].Policies);
        Assert.Equal("e1", c.Profiles[1].Exits![1]);
        way.ChooseAll("e2", p);
        Assert.True(way.Single(p) == "e2" && !way.IsOn(p, 1));
        c.SetWays(way, 1);
        Assert.All(c.Profiles, x => Assert.Null(x.Exits));
        // The first choice of a new one is its own exit too.
        var (fresh, its) = (new Policy { Id = 2, Name = "b" }, new PolicyExits());
        its.Profiles.Add(1);
        its.Choose("e1", fresh, 1);
        Assert.Equal("e1", fresh.Exit);
        Assert.Empty(its.Other);
    }

    [Fact]
    public void WhereAnExitLeads()
    {
        var c = Config();
        Assert.Equal("A · else blocked", c.Detail(c.Exits[0], "this computer"));
        Assert.Equal("Flat, by its policy “Apps” · else out directly", c.Detail(c.Exits[1], "this computer"));
        Assert.Equal(["e1", "e2", "direct", "block", "tunnel:b", "router:R"], c.ExitChoices("e1").Select(x => x.Id).Append("router:R").Distinct());
        Assert.Equal("gone", c.ExitChoices("gone")[0].Id);
    }
}
