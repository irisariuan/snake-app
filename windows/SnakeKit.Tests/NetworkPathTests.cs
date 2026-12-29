using Xunit;

namespace SnakeKit.Tests;

public class NetworkPathTests
{
    [Fact]
    public void WhatItSays()
    {
        var p = Json.Read<NetworkPath>("""{"text":"t","hops":[{"kind":"router","name":"Home","state":"skipped"},{"kind":"server","name":"Tokyo","state":"straight","ms":23.4,"protocol":"Mamba"},{"kind":"server","name":"Osaka","state":"passed","can_skip":true,"notes":["a","b"]}]}""");
        Assert.Equal(["Skipped", "Connected straight to it \u00b7 23 ms \u00b7 Mamba", "Traffic goes through it \u00b7 can be skipped"], p.Hops.Select(h => h.StateText));
        Assert.Equal(["a", "b"], p.Hops[2].Notes);
        Assert.Equal("exit=a%26b", NetworkPath.OfExit("a&b"));
        Assert.Equal("tunnel=a%26b%2Fc", NetworkPath.OfTunnel("a&b/c"));
    }

    [Fact]
    public void FastHopIsKept()
    {
        Assert.DoesNotContain("fast_hop", Json.Write(new Tunnel { Id = "a" }));
        var on = Json.Write(new Tunnel { Id = "a", FastHop = true });
        Assert.Contains("\"fast_hop\":true", on);
        Assert.True(Json.Read<Tunnel>(on).FastHop);
    }

    [Fact]
    public async Task TheDemoHasAPath()
    {
        var demo = new DemoHelper();
        Assert.Equal(["passed", "passed", "passed"], (await demo.PathAsync(NetworkPath.OfTunnel("lab"))).Hops.Select(h => h.State));
        Assert.Equal(["skipped", "straight", "passed"], (await demo.PathAsync(NetworkPath.OfPolicy(1))).Hops.Select(h => h.State));
        Assert.Empty((await demo.PathAsync(NetworkPath.OfPolicy(3))).Hops); // it is off
    }
}
