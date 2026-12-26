using SnakeKit;
using Xunit;

/// The cases of mac/Tests/SnakeKitTests/DeviceCardsTests.swift.
public class DeviceCardsTests
{
    private static Tunnel To(string id, string server) =>
        new() { Id = id, Name = id, Type = TunnelType.Snakey, Conf = $$"""{"name":"Phone","pin":"sha256:mine","server_pin":"{{server}}"}""" };

    /// A saved router, the tunnel to it and the managed router are one card.
    [Fact]
    public void OneCardPerDevice()
    {
        var c = new ClientConfig
        {
            Routers = [new() { Key = "K1", Name = "Flat" }, new() { Key = "K2", Name = "Office", Tunnel = "office" }],
            Tunnels = [To("flat", "sha256:flat"), To("office", "sha256:office"), To("other", "sha256:x")],
        };
        var list = Json.Read<List<Computer>>("""
            [{"id":"a","name":"RT-BE88U","addr":"192.168.50.1:7446","system":"linux","router":true,"router_key":"K1","server_pin":"sha256:flat"},
             {"id":"b","name":"Studio","addr":"studio.local:7446","system":"darwin"}]
            """);
        var cards = DeviceCard.All(c, list);
        Assert.Equal(["Flat", "Office", "Studio"], cards.Select(x => x.Name));
        Assert.Equal(["flat", "office", ""], cards.Select(x => string.Join(",", x.Tunnels.Select(t => t.Id))));
        Assert.Equal(["Router", "Router", "Mac"], cards.Select(x => x.Kind));
        Assert.Equal("a", cards.Find(["router:K1"])?.Computer?.Id);
        // Its page stays when one of the two goes.
        Assert.Equal("K1", DeviceCard.All(c, []).Find(cards[0].Ids)?.Router?.Key);
        Assert.Equal("a", DeviceCard.All(new(), list).Find(["router:K1", .. cards[0].Ids])?.Computer?.Id);
        Assert.Null(cards.Find(["computer:gone"]));
        Assert.Equal("Router · used as a tunnel · you manage it", cards[0].Line(null, c));
        c.Exits = [new() { Id = "e", Name = "By Flat", Kind = ExitKind.Router, Router = "K1" }];
        Assert.Equal("Router · used by exits · used as a tunnel · you manage it", cards[0].Line(null, c));
        Assert.Contains("By Flat", c.WhatForgettingDoes("K1", followed: false));
        Assert.Single(cards, x => x.Matches("be88"));
        Assert.Equal(3, cards.Count(x => x.Matches("")));
    }

    /// One router key is one card, whoever else says it has it.
    [Fact]
    public void SameKeyTwice()
    {
        List<Computer> both = [new() { Id = "a", Name = "A", RouterKey = "K1" }, new() { Id = "b", Name = "B", RouterKey = "K1" }];
        Assert.Equal(["computer:a", "computer:b"], DeviceCard.All(new() { Routers = [new() { Key = "K1", Name = "Flat" }] }, both).Select(x => x.Ids[0]));
    }

    /// What a computer says does not change a router that is saved.
    [Fact]
    public void UsesTheRouterOfAComputer()
    {
        var a = new Computer { Id = "a", Name = "A", RouterKey = "K1", ServerPin = "sha256:flat" };
        var c = new ClientConfig { Tunnels = [To("flat", "sha256:flat")] };
        c.UseRouterOf(a);
        var r = Assert.Single(c.Routers);
        Assert.Equal(("K1", "A", "flat", Mode.Connected), (r.Key, r.Name, r.Tunnel, c.Mode));
        a.Name = "Other";
        c.UseRouterOf(a);
        Assert.Equal("A", Assert.Single(c.Routers).Name);
        c = new();
        c.UseRouterOf(new() { Id = "b" });
        Assert.Empty(c.Routers);
    }

    [Fact]
    public void AFreeName()
    {
        var s = new ServerConfig { Devices = [new() { Name = "Phone", Pin = "p1" }, new() { Name = "phone 2", Pin = "p2" }] };
        var d = s.NewDevice("Phone", new() { Pin = "p3", MambaKey = "m" });
        Assert.Equal(("Phone 3", "p3", "m"), (d.Name, d.Pin, d.MambaKey));
    }

    /// Who comes both to connect and to manage is there once.
    [Fact]
    public void EachVisitorOnce()
    {
        var view = new ServerView
        {
            Config = new() { Devices = [new() { Name = "Phone" }, new() { Name = "Laptop" }] },
            Status = new() { Sessions = [new() { Device = "Laptop" }] },
        };
        var all = DeviceVisitor.All(view.Config, new() { Controllers = [new() { Name = "phone" }, new() { Name = "Tablet" }] });
        Assert.Equal(["Phone", "Laptop", "Tablet"], all.Select(v => v.Name));
        Assert.Equal(["May connect · may manage", "Connected", "May manage"], all.Select(v => v.Line(view)));
    }
}
