using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

/// The same cases as mac/Tests/SnakeKitTests/StillBlockedTests.swift.
public class StillBlockedTests
{
    private const string Some = "Still blocked for “Below” because of a policy higher in the list: “Wide”";
    private const string All = "Still blocked because of a policy higher in the list: “Wide”";

    /// "Wide" blocks QUIC and IPv6, between two policies of the other exit.
    private static ClientConfig Config() => new()
    {
        UseExits = true,
        Routers = [new() { Key = "R", Name = "Flat" }],
        Exits =
        [
            new() { Id = "e1", Name = "Strict", Tunnels = ["a"], Leak = new() { BlockQuic = true, Ipv6 = Words.Ipv6Block } },
            new() { Id = "e2", Name = "Open", Tunnels = ["a"] },
        ],
        Policies =
        [
            new() { Id = 1, Name = "Above", Exit = "e2", Domains = ["0.example"] },
            new() { Id = 2, Name = "Wide", Exit = "e1", Domains = ["1.example"] },
            new() { Id = 3, Name = "Below", Exit = "e2", Domains = ["2.example"] },
        ],
    };

    private static string? Quic(ClientConfig c, string? key = null) => c.StillBlockedForExit(WideOption.Quic, "e2", key);

    [Fact]
    public void SaysWhichPolicy()
    {
        var c = Config();
        Assert.Equal((Some, Some), (Quic(c), c.StillBlockedForExit(WideOption.Ipv6, "e2", null)));
        Assert.Null(c.StillBlockedForExit(WideOption.Dot, "e2", null));
        Assert.Null(c.StillBlockedForExit(WideOption.Doh, "e2", null));
        // Its own exit's choice is the one shown.
        Assert.Null(c.StillBlockedForExit(WideOption.Quic, "e1", null));
        Assert.Null(c.StillBlockedForExit(WideOption.Quic, "new", null));
        Assert.Equal(All, c.StillBlockedForPolicy(WideOption.Quic, 3, null));
        Assert.Null(c.StillBlockedForPolicy(WideOption.Quic, 1, null));
        c.Policies.RemoveAt(0);
        Assert.Equal(All, Quic(c));
    }

    [Fact]
    public void OnlyWhereItCounts()
    {
        static string? With(Action<ClientConfig> edit)
        {
            var c = Config();
            edit(c);
            return Quic(c);
        }
        // For its own programs only.
        Assert.Null(With(c => c.Policies[1].Apps = ["name:Browser"]));
        Assert.Null(With(c => (c.Policies[1].Apps, c.Policies[1].Domains) = (["[tag=b;route=false]:name:Browser"], ["app[tag=b]:b.example"])));
        Assert.Equal(Some, With(c => c.Policies[1].Apps = ["[tag=b;route=false]:name:Browser"]));
        Assert.Null(With(c => c.Policies[1].Domains = ["app:(name:Browser):b.example"]));
        // A program that it leaves out.
        Assert.Equal(Some, With(c => c.Policies[1].ExcludeApps = ["name:Browser"]));
        Assert.Null(With(c => (c.Policies[1].ExcludeApps, c.Policies[2].Apps) = (["name:Browser"], ["name:Browser"])));
        Assert.Null(With(c => (c.Policies[1].ExcludeApps, c.Policies[2].Apps) = (["name:Browser"], ["[tag=b]:name:Browser"])));
        // One above takes everything, or it does itself.
        Assert.Null(With(c => c.Policies[0].AllTraffic = true));
        Assert.Equal(Some, With(c => (c.Policies[0].AllTraffic, c.Policies[0].Enabled) = (true, false)));
        Assert.Equal(Some, With(c => c.Policies[1].AllTraffic = true));
        // Off, or without a tunnel.
        Assert.Null(With(c => c.Policies[1].Enabled = false));
        Assert.Null(With(c => c.Exits[0].Kind = ExitKind.Direct));
        Assert.Null(With(c => c.Exits[0].Leak = null));
        // By a rule list.
        Assert.Equal(Some, With(c =>
        {
            c.RuleLists = [new() { Name = "L", Asns = [64496] }];
            (c.Policies[1].Domains, c.Policies[1].Lists) = (["app:(name:Browser):b.example"], ["L"]);
        }));
    }

    [Fact]
    public void GoesByThePlaceAndProfile()
    {
        var c = Config();
        (c.Exits[0].Kind, c.Exits[0].Router) = (ExitKind.Router, "R");
        // On the router's own network the router carries it.
        Assert.Equal([Some, null, Some], new[] { null, "R", "other" }.Select(k => Quic(c, k)));
        c = Config();
        c.Profiles = [new() { Id = 1, Name = "Home", Routers = ["R"], Policies = [1, 3] }];
        Assert.Equal((Some, null), (Quic(c), Quic(c, "R")));
        c.Profiles[0].Policies = [1, 2, 3];
        c.Profiles[0].Exits = new() { [2] = "e2", [3] = "e1" };
        Assert.Null(Quic(c, "R"));
    }
}
