using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class HealthTests
{
    private static string? Text(string health, bool running = true) => Json.Read<TunnelStatus>(
        $$"""{"id":"a","name":"A","type":"wireguard","running":{{(running ? "true" : "false")}}{{(health.Length == 0 ? "" : ",\"health\":" + health)}}}""").HealthText;

    [Fact]
    public void WhatTheRowSays()
    {
        Assert.Null(Text(""));
        const string good = """{"checked":"2026-12-22T20:00:00Z","ok":true,"rtt_ms":23.4,"exit_ip":"203.0.113.9","country":"JP"}""";
        Assert.Equal("Answers in 23 ms \u00b7 comes out in Japan (203.0.113.9)", Text(good));
        Assert.Null(Text(good, running: false));
        Assert.Equal("Answers in 1 ms \u00b7 country not known", Text("""{"ok":true,"rtt_ms":0.2,"country_error":"x"}"""));
        Assert.Equal("Nothing answers through it: no answer within 4s", Text("""{"ok":false,"down":true,"error":"no answer within 4s"}"""));
        Assert.Equal("No answer to the last check: no answer within 4s", Text("""{"ok":true,"error":"no answer within 4s","country":"JP"}"""));
        Assert.Equal("The tunnel does not lead to the internet", Text("""{"ok":false,"error":"the tunnel does not lead to the internet"}"""));
    }

    [Fact]
    public void CountriesByName()
    {
        Assert.Equal("Japan", Countries.Name("JP"));
        Assert.Equal("QQ", Countries.Name("QQ"));
        Assert.True(Countries.All().Count > 200);
        Assert.Contains(Countries.All("QQ"), c => c.Code == "QQ");
        Assert.Equal(Countries.All().Count, Countries.All("JP").Count);
    }

    [Fact]
    public void APolicyKeepsItsCountry()
    {
        var p = new Policy { Country = "JP" };
        Assert.Contains("\"expected_country\":\"JP\"", Json.Write(p));
        Assert.Equal("JP", Json.Read<Policy>(Json.Write(p)).Country);
        Assert.DoesNotContain("country", Json.Write(new Policy()));
    }

    [Fact]
    public async Task TheDemoChecks()
    {
        var demo = new DemoHelper();
        var id = (await demo.StatusAsync()).Tunnels[0].Id;
        Assert.Null((await demo.StatusAsync()).Tunnels[0].Health);
        var h = await demo.CheckTunnelAsync(id);
        Assert.Equal(h.Text, (await demo.StatusAsync()).Tunnels[0].HealthText);
    }
}
