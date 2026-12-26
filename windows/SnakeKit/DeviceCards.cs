using System.Globalization;

namespace SnakeKit;

// The rules of mac/Sources/SnakeKit/DeviceCards.swift: a change here goes there too.

/// One other device, with everything it is to this one: a router whose
/// policies and tunnels exits use, a computer that is managed from here,
/// and a server that a tunnel leads to. Each was set up by itself, so the
/// same device can be all three.
public sealed record DeviceCard(RouterLink? Router, Computer? Computer)
{
    /// The tunnels of this device that lead to it.
    public List<Tunnel> Tunnels { get; init; } = [];

    public static string OfComputer(string id) => "computer:" + id;
    public static string OfRouter(string key) => "router:" + key;

    /// All that a page of it is found by. One of the two can go while the
    /// page is open: the page keeps them, and finds it with Find.
    public List<string> Ids =>
        [.. new[] { Computer is null ? null : OfComputer(Computer.Id), Router is null ? null : OfRouter(Router.Key) }.OfType<string>()];

    public bool IsRouter => Router is not null || Computer?.Router == true;

    public string Name => Router?.Name is { Length: > 0 } name ? name : Computer?.Name ?? Router?.Shown ?? "";

    /// What kind of device it is.
    public string Kind => IsRouter ? Tr.T("Router") : Computer?.System switch
    {
        "darwin" => Tr.T("Mac"), "windows" => Tr.T("Windows PC"), "linux" => Tr.T("Linux computer"), _ => Tr.T("Computer"),
    };

    /// The router's group and tags; "": none.
    public string Labels => string.Join(" · ", new[] { Router?.Group ?? "" }.Concat(Router?.Tags ?? []).Where(t => t.Length > 0));

    /// The router of this network.
    public bool IsHere(HelperStatus? status) => Router is not null && status?.Home is { State: HomeStatus.Home } home && home.Key == Router.Key;

    /// What it is to this device, in a line: "Router · here now · policies followed".
    public string Line(HelperStatus? status, ClientConfig config)
    {
        List<string> words = [Kind];
        if (IsHere(status)) words.Add(Tr.T("here now"));
        if (Router is not null)
        {
            if (status?.FollowOf(Router.Key) is not null) words.Add(Tr.T("policies followed"));
            if (config.ExitsByRouter(Router.Key).Any()) words.Add(Tr.T("used by exits"));
        }
        if (Tunnels.Count > 0) words.Add(Tr.T("used as a tunnel"));
        if (Computer is not null) words.Add(Tr.T("you manage it"));
        return string.Join(" · ", words);
    }

    /// Whether the search field's text finds it.
    public bool Matches(string search)
    {
        var q = search.Trim();
        return q.Length == 0 || Router?.Matches(q) == true || Tunnels.Select(t => t.Name).Prepend(Computer?.Name ?? "").Prepend(Name).Any(t =>
            CultureInfo.InvariantCulture.CompareInfo.IndexOf(t, q, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0);
    }

    /// The saved routers, then the computers that are none of them. Tunnels
    /// to a server that is neither have no card: they are exits only.
    public static List<DeviceCard> All(ClientConfig config, IEnumerable<Computer> computers)
    {
        var rest = computers.ToList();
        var cards = config.Routers.Select(r =>
        {
            var c = rest.Find(x => x.RouterKey == r.Key);
            if (c is not null) rest.Remove(c);
            return new DeviceCard(r, c);
        }).ToList();
        cards.AddRange(rest.Select(c => new DeviceCard(null, c)));
        var servers = config.Tunnels.Select(t => (Tunnel: t, Pin: t.SnakeyServerPin())).ToList();
        return cards.ConvertAll(c => c with
        {
            Tunnels = [.. servers.Where(s => s.Tunnel.Id == c.Router?.Tunnel || s.Pin is not null && s.Pin == c.Computer?.ServerPin).Select(s => s.Tunnel)],
        });
    }
}

/// A device that comes to this one: through its Snake Server, to manage it,
/// or both. The two are paired apart, so the name is what they have in common.
public sealed class DeviceVisitor(string name)
{
    public string Name { get; } = name;
    public ServerDevice? Server { get; private set; }
    public List<VpnClient> Clients { get; } = [];
    public Controller? Controller { get; private set; }

    /// What it may do here, in a line.
    public string Line(ServerView? view)
    {
        List<string> words = [];
        if (Server is { } d) words.Add(view?.Status.Sessions.Any(s => s.Device == d.Name) == true ? Tr.T("connected") : Tr.T("may connect"));
        foreach (var c in Clients)
        {
            var on = (c.Vpn == ServerVpn.OpenVpn ? view?.OpenVpn : view?.WireGuard)?.Connected.Any(x => x.Name == c.Name) == true;
            words.Add(on ? Tr.F($"connected with {c.Vpn.Shown()}") : Tr.F($"may connect with {c.Vpn.Shown()}"));
        }
        if (Controller is not null) words.Add(Tr.T("may manage"));
        var line = string.Join(" · ", words);
        return line.Length == 0 ? line : char.ToUpper(line[0], CultureInfo.CurrentCulture) + line[1..];
    }

    public static List<DeviceVisitor> All(ServerConfig? server, ControlView? control)
    {
        List<DeviceVisitor> all = [];
        DeviceVisitor Named(string name)
        {
            if (all.Find(v => string.Equals(v.Name, name, StringComparison.OrdinalIgnoreCase)) is { } known) return known;
            all.Add(new(name));
            return all[^1];
        }
        foreach (var d in server?.Devices ?? []) Named(d.Name).Server = d;
        foreach (var vpn in new[] { ServerVpn.OpenVpn, ServerVpn.WireGuard })
            foreach (var c in server?.ClientsOf(vpn) ?? []) Named(c.Name).Clients.Add(c);
        foreach (var c in control?.Controllers ?? []) Named(c.Name).Controller = c;
        return all;
    }
}

public static class DeviceCards
{
    /// The card with one of these ids, the first ones before the others.
    public static DeviceCard? Find(this IEnumerable<DeviceCard> cards, IEnumerable<string> ids)
    {
        var all = cards.ToList();
        return ids.Select(id => all.Find(c => c.Ids.Contains(id))).FirstOrDefault(c => c is not null);
    }

    /// The exits that go through a router.
    public static IEnumerable<Exit> ExitsByRouter(this ClientConfig c, string? router) => c.Exits.Where(e => e.Kind == ExitKind.Router && e.Router == router);

    /// Saves the router that a managed computer turned out to be, with this
    /// device's tunnel to its server. One that is saved stays as it is: a
    /// computer may say what it likes.
    public static void UseRouterOf(this ClientConfig config, Computer c)
    {
        if (c.RouterKey is not { Length: > 0 } key || config.Routers.Any(r => r.Key == key)) return;
        config.Mode = Mode.Connected;
        config.Routers.Add(new RouterLink
        {
            Key = key, Name = c.Name, Group = config.Routers.Select(r => r.Group).FirstOrDefault(g => !string.IsNullOrEmpty(g)),
            Tunnel = c.ServerPin is { Length: > 0 } pin ? config.Tunnels.Find(t => t.SnakeyServerPin() == pin)?.Id : null,
        });
    }

    /// What forgetting a router does, for the question.
    public static string WhatForgettingDoes(this ClientConfig c, string key, bool followed)
    {
        var through = c.ExitsByRouter(key).Select(e => e.Name).ToList();
        var own = c.UseExits == true ? [] : c.Policies.Where(p => p.Action == Words.Via && p.Via == key).Select(p => p.Name).ToList();
        return Tr.T("Nothing goes through it any more, until you save it again.") +
            (through.Count > 0 ? Tr.F($" These exits go through it: {string.Join(", ", through)}. Each then uses its own tunnels. The policies of one without any go out directly, or are blocked if they may not leave without a tunnel.") : "") +
            (own.Count > 0 ? Tr.F($" These policies go via it: {string.Join(", ", own)}. Each changes to its own tunnels. One without any then goes out directly, or is blocked if it may not leave without a tunnel.") : "") +
            (followed ? Tr.T(" The policies followed from it stay, as your own.") : "");
    }

    /// A device that connects with these keys, by a name that is free here.
    public static ServerDevice NewDevice(this ServerConfig c, string name, SnakeyImport made)
    {
        var free = name;
        for (var n = 2; c.NameTaken(free); n++) free = $"{name} {n}";
        return new ServerDevice { Name = free, Pin = made.Pin, MambaKey = made.MambaKey ?? "" };
    }
}
