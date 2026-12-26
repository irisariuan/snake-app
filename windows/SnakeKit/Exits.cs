using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

// Named ways out that policies share (snake-core config.Exit), the same as
// mac/Sources/SnakeKit/Exits.swift. A policy says what it catches, its exit
// where that goes, and a profile which exit a policy has while it runs.

public enum ExitKind { Tunnels, Router, Direct, Block }

/// What an exit brought from another device names and this one lacks (config.Missing).
public sealed class Missing
{
    public const string Tunnel = "tunnel", Router = "router", Choice = "choice";

    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("type")] public string? Type { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// Another device uses its own tunnel here, and this one has none (SyncOwn.swift).
    [JsonIgnore] public bool IsElsewhere => Kind == Tunnel && Type == "own";
}

/// A policy with an exit takes nothing of its own older settings (Action to
/// OtherRouters, Tunnels, KillSwitch, Country, Selection, Leak), nor of its
/// folder's or the Default page's. The helper writes those itself, for older
/// programs.
public sealed class Exit
{
    /// The two that are always there and not in the settings.
    public const string DirectId = "direct", BlockId = "block";

    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    /// Null: tunnels, or a kind this app does not know.
    [JsonPropertyName("kind")] public string? KindWord { get; set; }
    /// With a router they are used while its tunnel cannot be.
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    /// As Policy.Selection and Policy.Country.
    [JsonPropertyName("selection")] public string? Selection { get; set; }
    [JsonPropertyName("expected_country")] public string? Country { get; set; }
    /// Blocks instead of going out directly.
    [JsonPropertyName("kill_switch")] public bool KillSwitch { get; set; }
    [JsonPropertyName("leak")] public Leak? Leak { get; set; }
    /// The saved router's key, its policy (null: its own rules decide) and the tunnel picked in that.
    [JsonPropertyName("router")] public string? Router { get; set; }
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    [JsonPropertyName("router_tunnel")] public string? RouterTunnel { get; set; }
    /// Words.FallbackBlock: not the tunnels while the router cannot be reached.
    [JsonPropertyName("fallback")] public string? Fallback { get; set; }
    [JsonPropertyName("missing")] public List<Missing> Missing { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore]
    public ExitKind Kind
    {
        get => KindWord switch { "router" => ExitKind.Router, "direct" => ExitKind.Direct, "block" => ExitKind.Block, _ => ExitKind.Tunnels };
        set { if (value != Kind) KindWord = value switch { ExitKind.Router => "router", ExitKind.Direct => "direct", ExitKind.Block => "block", _ => null }; }
    }

    /// It goes by the order of its tunnels, not by what they measure.
    [JsonIgnore] public bool IsOrdered => string.IsNullOrEmpty(Selection) || Selection == "priority";
    [JsonIgnore] public bool BlocksWithoutRouter => Fallback == Words.FallbackBlock;

    /// Nothing leaves without its way, by its settings. "Block" while the
    /// router cannot be reached means the kill switch too: on the router's
    /// own network only that counts.
    [JsonIgnore] public bool BlocksOtherwise => KillSwitch || (Kind == ExitKind.Router && BlocksWithoutRouter);

    /// The same, or as something it names is not on this device.
    [JsonIgnore] public bool Holds => BlocksOtherwise || Missing.Count > 0;

    public Exit Copy() => Json.Read<Exit>(Json.Write(this));

    public static Exit Direct => new() { Id = DirectId, Name = Tr.T("Direct"), Kind = ExitKind.Direct };
    public static Exit Block => new() { Id = BlockId, Name = Tr.T("Block"), Kind = ExitKind.Block };

    // In the place of an exit's id, until the settings are saved
    // (SettleExits): one that is only this tunnel or router.
    public static string OnlyTunnel(string id) => "tunnel:" + id;
    public static string OnlyRouter(string key) => "router:" + key;

    /// The policy as this exit has it route, on a copy.
    public Policy Give(Policy policy)
    {
        var p = policy.Copy();
        p.DropOlder();
        p.Tunnels = [.. Tunnels];
        (p.Selection, p.Country, p.Leak) = (Selection, Country, Leak);
        p.KillSwitch = Holds || Kind == ExitKind.Direct;
        switch (Kind)
        {
            case ExitKind.Tunnels: p.OtherRouters = new Place { Action = Words.Tunnel }; break;
            case ExitKind.Direct: p.Action = Words.Direct; p.OtherRouters = new Place { Action = Words.Direct }; break;
            case ExitKind.Block: p.Action = Words.Block; p.OtherRouters = new Place { Action = Words.Block }; break;
            case ExitKind.Router:
                (p.Action, p.Via, p.ViaFallback) = (Words.Via, Router, Fallback);
                p.OtherRouters = new Place { Action = Words.Via, Via = Router };
                if (!string.IsNullOrEmpty(Router))
                    p.AtRouters = new()
                    {
                        [Router] = string.IsNullOrEmpty(RouterPolicy) ? new Place { Action = Words.RouterDecides }
                            : new Place { Action = Words.RouterPolicy, RouterPolicy = RouterPolicy, RouterTunnel = RouterTunnel },
                    };
                break;
        }
        return p;
    }
}

/// Where a policy is on, and which exit it has there, while its editor is
/// open: Policy.Enabled and Policy.Exit are for while no profile runs.
public sealed class PolicyExits
{
    /// The profiles it is in.
    public HashSet<int> Profiles { get; } = [];
    /// Those where it has another exit than its own.
    public Dictionary<int, string> Other { get; private set; } = [];
    /// The profiles there were: what came since says itself what the policy
    /// does. Null: all.
    public HashSet<int>? Known { get; init; }

    public bool IsOn(Policy p, int? profile) => profile is { } id ? Profiles.Contains(id) : p.Enabled;

    public string Exit(Policy p, int? profile) => profile is { } id && Other.TryGetValue(id, out var other) ? other : p.Exit ?? "";

    /// The one exit it has wherever it is on; "": several, or none yet.
    public string Single(Policy p)
    {
        var all = Profiles.Select(id => Exit(p, id)).ToHashSet();
        if (p.Enabled || Profiles.Count == 0) all.Add(p.Exit ?? "");
        return all.Count == 1 ? all.First() : "";
    }

    public void Switch(bool on, Policy p, int? profile)
    {
        if (profile is not { } id)
        {
            p.Enabled = on;
            return;
        }
        // Chosen here, whenever the profile came.
        Known?.Add(id);
        if (on) Profiles.Add(id);
        else Profiles.Remove(id);
    }

    /// On, through this exit.
    public void Choose(string id, Policy p, int? profile)
    {
        Switch(true, p, profile);
        if (profile is { } at && !string.IsNullOrEmpty(p.Exit))
        {
            if (id == p.Exit) Other.Remove(at);
            else Other[at] = id;
            return;
        }
        // What the profiles do stays as it was.
        if (!string.IsNullOrEmpty(p.Exit)) foreach (var pr in Profiles) Other.TryAdd(pr, p.Exit);
        p.Exit = id;
        Other = Other.Where(x => x.Value != id).ToDictionary();
    }

    /// The same everywhere.
    public void ChooseAll(string id, Policy p)
    {
        p.Exit = id;
        Other.Clear();
    }
}

public static class Exits
{
    /// Where a new exit and a new policy start: encrypted DNS that would get
    /// around the tunnel is refused, and calls go the way of their site.
    internal static Leak UsualLeak => new() { BlockDot = true, BlockDoh = true, WebRtc = true };

    /// Without the settings that its exit replaces.
    public static void DropOlder(this Policy p)
    {
        (p.Action, p.Via, p.ViaFallback, p.AtRouters, p.OtherRouters, p.RouterPolicy) = (null, null, null, null, null, null);
        (p.KillSwitch, p.Leak, p.Selection, p.Country) = (null, null, null, null);
        p.Tunnels = [];
        p.Extra?.Remove("router_policies");
        p.Extra?.Remove("missing");
        if (p.Extra is { Count: 0 }) p.Extra = null;
    }

    // Reading

    /// The exit with this id, also the two built in ones, and one that is
    /// made only when the settings are saved.
    public static Exit? ExitOf(this ClientConfig c, string? id) => id switch
    {
        null or "" => null,
        Exit.DirectId => Exit.Direct,
        Exit.BlockId => Exit.Block,
        _ => c.Exits.Find(e => e.Id == id) ?? c.ToMake(id),
    };

    /// The exit a policy has while a profile runs (null: none does). "": it
    /// goes by its own settings, as one followed from a router does.
    public static string ExitIdOf(this ClientConfig c, Policy p, int? profileId)
    {
        if (p.From is not null) return "";
        return c.Profiles.Find(x => x.Id == profileId)?.Exits?.GetValueOrDefault(p.Id) is { Length: > 0 } other ? other : p.Exit ?? "";
    }

    /// The policy as it routes while a profile runs, on a copy.
    public static Policy Effective(this ClientConfig c, Policy p, int? profileId)
    {
        if (c.ExitOf(c.ExitIdOf(p, profileId)) is { } e)
        {
            var given = e.Give(p);
            given.Leak = c.Chosen(given.Leak);
            return given;
        }
        var own = p.Copy();
        own.Tunnels = [.. c.TunnelsOf(p)];
        (own.KillSwitch, own.Leak) = (c.KillSwitchOf(p), c.LeakOf(p));
        return own;
    }

    /// The policies that have this exit somewhere, on or not.
    public static List<Policy> PoliciesWithExit(this ClientConfig c, string id) =>
        [.. c.Policies.Where(p => p.From is null && (p.Exit == id || c.Profiles.Any(x => x.Exits?.GetValueOrDefault(p.Id) == id)))];

    /// Where an exit leads, in a few words. here: AppModel.Here.
    public static string Summary(this ClientConfig c, Exit e, string here)
    {
        var named = e.Tunnels.Select(id => c.Tunnels.Find(t => t.Id == id)?.Name).OfType<string>()
            .Concat(e.Missing.Where(m => m.Kind == Missing.Tunnel).Select(m => Tr.F($"{m.Name} (not on {here})")));
        var list = string.Join(e.IsOrdered ? Tr.T(", then ") : ", ", named);
        switch (e.Kind)
        {
            case ExitKind.Direct: return Tr.T("Out as it is, without a tunnel");
            case ExitKind.Block: return e.KillSwitch ? Tr.T("Refused, also while Snake is paused") : Tr.T("Refused");
            case ExitKind.Tunnels: return list.Length > 0 ? list : Tr.T("No tunnel chosen yet");
        }
        var name = c.Routers.Find(r => r.Key == e.Router)?.Shown ?? e.Missing.Find(m => m.Kind == Missing.Router)?.Name ?? Tr.T("a router not saved here");
        var what = string.IsNullOrEmpty(e.RouterPolicy) ? Tr.F($"{name}, by its own rules") : Tr.F($"{name}, by its policy “{e.RouterPolicy}”");
        return what + (e.BlocksWithoutRouter ? Tr.T(", else blocked") : list.Length == 0 ? "" : Tr.T(", else ") + list);
    }

    /// The same with what counts when nothing of it works.
    public static string Detail(this ClientConfig c, Exit e, string here)
    {
        var parts = new List<string> { c.Summary(e, here) };
        if (!string.IsNullOrEmpty(e.Country)) parts.Add(Tr.F($"only in {Countries.Name(e.Country)}"));
        if (e.Kind is ExitKind.Tunnels or ExitKind.Router) parts.Add(e.Holds ? Tr.T("else blocked") : Tr.T("else out directly"));
        return string.Join(" · ", parts);
    }

    // Choosing

    /// The saved tunnels and routers that no exit is about alone.
    public static List<Tunnel> TunnelsWithoutExit(this ClientConfig c) =>
        [.. c.Tunnels.Where(t => !c.Exits.Any(e => e.Kind == ExitKind.Tunnels && e.Tunnels is [var one] && one == t.Id))];

    public static List<RouterLink> RoutersWithoutExit(this ClientConfig c) =>
        [.. c.Routers.Where(r => !c.Exits.Any(e => e.Kind == ExitKind.Router && e.Router == r.Key))];

    /// The ways out to choose from: their ids, and what they are called.
    public static List<(string Id, string Name)> ExitChoices(this ClientConfig c, string chosen)
    {
        var all = new List<(string, string)>();
        if (chosen.Length > 0 && c.ExitOf(chosen) is null) all.Add((chosen, Tr.T("An exit that is gone")));
        all.AddRange(c.Exits.Select(e => (e.Id, e.Name)));
        all.Add((Exit.DirectId, Tr.T("Direct")));
        all.Add((Exit.BlockId, Tr.T("Block")));
        all.AddRange(c.TunnelsWithoutExit().Select(t => (Exit.OnlyTunnel(t.Id), Tr.F($"Tunnel {t.Label}"))));
        all.AddRange(c.RoutersWithoutExit().Select(r => (Exit.OnlyRouter(r.Key), Tr.F($"Router {r.Shown}"))));
        return all;
    }

    private static Exit? ToMake(this ClientConfig c, string id)
    {
        if (c.Tunnels.Find(t => Exit.OnlyTunnel(t.Id) == id) is { } tunnel)
        {
            var e = c.NewExit(tunnel.Name);
            (e.Id, e.Tunnels) = (id, [tunnel.Id]);
            return e;
        }
        if (c.Routers.Find(r => Exit.OnlyRouter(r.Key) == id) is { } router)
        {
            var e = c.NewExit(router.Shown);
            (e.Id, e.Kind, e.Router) = (id, ExitKind.Router, router.Key);
            return e;
        }
        return null;
    }

    /// Makes the exits that were chosen by a tunnel or router alone.
    public static void SettleExits(this ClientConfig c)
    {
        foreach (var tag in c.Policies.Select(p => p.Exit).Concat(c.Profiles.SelectMany(p => p.Exits?.Values ?? Enumerable.Empty<string>())).OfType<string>().Distinct().Order(StringComparer.Ordinal).ToList())
        {
            if (c.Exits.Exists(e => e.Id == tag) || c.ToMake(tag) is not { } made) continue;
            var same = c.Exits.Find(e => e.Kind == made.Kind && e.Tunnels.SequenceEqual(made.Tunnels) && (e.Router ?? "") == (made.Router ?? "") && e.KillSwitch == made.KillSwitch &&
                (e.Kind == ExitKind.Tunnels || string.IsNullOrEmpty(e.RouterPolicy)));
            var id = same?.Id ?? c.NextExitId();
            if (same is null)
            {
                made.Id = id;
                c.Exits.Add(made);
            }
            c.ReplaceExit(tag, id);
        }
    }

    private static void ReplaceExit(this ClientConfig c, string old, string now)
    {
        foreach (var p in c.Policies.Where(p => p.Exit == old)) p.Exit = now;
        foreach (var p in c.Profiles)
            foreach (var policy in p.Exits?.Where(x => x.Value == old).Select(x => x.Key).ToList() ?? []) p.Exits![policy] = now;
    }

    private static string NextExitId(this ClientConfig c)
    {
        for (var n = 1; ; n++) if (!c.Exits.Exists(e => e.Id == $"e{n}")) return $"e{n}";
    }

    /// Whether another exit has this name: the helper refuses two alike.
    public static bool ExitNameTaken(this ClientConfig c, string name, string? except = null)
    {
        var k = name.Trim().ToLowerInvariant();
        return k.Length > 0 && c.Exits.Exists(e => e.Id != except && e.Name.Trim().ToLowerInvariant() == k);
    }

    /// A new exit, not saved yet. Nothing leaves without its tunnel.
    public static Exit NewExit(this ClientConfig c, string name = "")
    {
        var free = name;
        for (var n = 2; c.ExitNameTaken(free); n++) free = $"{name} {n}";
        return new() { Id = c.NextExitId(), Name = free, KillSwitch = true, Leak = UsualLeak };
    }

    /// The exit a new policy starts with: the person's first one that lets
    /// nothing out without its tunnel, else a tunnel without an exit, else
    /// what there is. Null: there is none to choose yet.
    internal static string? UsualExit(this ClientConfig c)
    {
        var own = c.Exits.FindAll(e => e.Kind == ExitKind.Tunnels && e.Tunnels.Count > 0);
        return own.Find(e => e.Holds)?.Id
            ?? (c.TunnelsWithoutExit().Find(t => t.Enabled) is { } t ? Exit.OnlyTunnel(t.Id) : null)
            ?? own.FirstOrDefault()?.Id
            ?? c.Exits.Find(e => e.Kind == ExitKind.Router)?.Id
            ?? (c.Routers.Count > 0 ? Exit.OnlyRouter(c.Routers[0].Key) : null);
    }

    // Changing

    /// Puts an exit in, new or changed.
    public static void PutExit(this ClientConfig c, Exit exit)
    {
        var e = exit.Copy();
        e.Name = e.Name.Trim();
        e.KillSwitch = e.BlocksOtherwise;
        if (e.Kind != ExitKind.Router)
        {
            (e.Router, e.RouterPolicy, e.RouterTunnel, e.Fallback) = (null, null, null, null);
            e.Missing.RemoveAll(m => m.Kind == Missing.Router);
        }
        if (e.Kind is ExitKind.Direct or ExitKind.Block) (e.Tunnels, e.Selection, e.Country, e.Missing) = ([], null, null, []);
        // What another device uses here was settled by choosing.
        if (e.Tunnels.Count > 0) e.Missing.RemoveAll(m => m.IsElsewhere);
        // It was blocked for want of a way: until it has one.
        var ends = c.Routers.Find(r => r.Key == e.Router)?.Tunnel is { } end && c.Tunnels.Exists(t => t.Id == end);
        if (e.Tunnels.Count > 0 || (e.Kind == ExitKind.Router && (ends || e.BlocksWithoutRouter))) e.Missing.RemoveAll(m => m.Kind == Missing.Choice);
        if (e.Leak is { IsEmpty: true }) e.Leak = null;
        var at = c.Exits.FindIndex(x => x.Id == e.Id);
        if (at >= 0) c.Exits[at] = e;
        else c.Exits.Add(e);
    }

    /// Takes an exit out; the policies that had it get another.
    public static void RemoveExit(this ClientConfig c, string id, string other)
    {
        c.ReplaceExit(id, other);
        c.Exits.RemoveAll(e => e.Id == id);
        foreach (var p in c.Profiles)
            foreach (var policy in p.Exits?.Where(x => c.Policies.Find(y => y.Id == x.Key)?.Exit == x.Value).Select(x => x.Key).ToList() ?? []) p.SetExit(policy, null);
    }

    /// Takes a policy out, and what the profiles say about it: the next new
    /// one may get its number.
    public static void RemovePolicy(this ClientConfig c, int id)
    {
        c.Policies.RemoveAll(p => p.Id == id);
        foreach (var p in c.Profiles)
        {
            p.Policies.Remove(id);
            p.SetExit(id, null);
        }
    }

    private static void SetExit(this Profile p, int policy, string? exit)
    {
        if (exit is not null) (p.Exits ??= [])[policy] = exit;
        else p.Exits?.Remove(policy);
        if (p.Exits is { Count: 0 }) p.Exits = null;
    }

    /// The tunnels an exit goes through: those tried for one connection.
    private static List<string> WayOf(this ClientConfig c, Exit e)
    {
        if (e.Kind == ExitKind.Tunnels) return e.Tunnels;
        if (e.Kind != ExitKind.Router) return [];
        List<string> way = c.Routers.Find(r => r.Key == e.Router)?.Tunnel is { Length: > 0 } end ? [end] : [];
        if (!e.BlocksWithoutRouter) way.AddRange(e.Tunnels);
        return way;
    }

    /// The exits that go through a tunnel, also by way of their router.
    public static IEnumerable<Exit> ExitsThrough(this ClientConfig c, string tunnel) => c.Exits.Where(e => c.WayOf(e).Contains(tunnel));

    /// The exits that keep a tunnel from being removed: those that name it,
    /// and those left without any tunnel that is on when it goes. An exit
    /// that is only this tunnel and that no policy has goes with it.
    public static List<Exit> ExitsKeeping(this ClientConfig c, string tunnel)
    {
        var on = c.Tunnels.Where(t => t.Enabled && t.Id != tunnel).Select(t => t.Id).ToHashSet();
        return [.. c.Exits.Where(e => c.WayOf(e) is var way && way.Contains(tunnel) && !c.GoesWith(e, tunnel) && (e.Tunnels.Contains(tunnel) || !way.Exists(on.Contains)))];
    }

    private static bool GoesWith(this ClientConfig c, Exit e, string tunnel) =>
        e.Kind == ExitKind.Tunnels && e.Tunnels is [var one] && one == tunnel && c.PoliciesWithExit(e.Id).Count == 0;

    /// Takes a tunnel that nothing keeps out of the exits.
    internal static void TakeTunnelFromExits(this ClientConfig c, string tunnel)
    {
        c.Exits.RemoveAll(e => c.GoesWith(e, tunnel));
        foreach (var e in c.Exits) e.Tunnels.Remove(tunnel);
    }

    /// What went to the router uses the exit's tunnels now; without any it is
    /// blocked if it was not to leave without one, else it goes out directly,
    /// as it did while the router could not be reached.
    internal static void TakeRouterFromExits(this ClientConfig c, string key)
    {
        foreach (var e in c.Exits.Where(e => e.Kind == ExitKind.Router && e.Router == key).ToList())
        {
            // One that waits for something is blocked now, and stays so.
            var strict = e.Holds;
            if ((e.Tunnels.Count == 0 && !e.Missing.Exists(m => m.Kind == Missing.Tunnel)) || c.PoliciesWithExit(e.Id).Count == 0)
            {
                c.RemoveExit(e.Id, strict ? Exit.BlockId : Exit.DirectId);
                continue;
            }
            e.KillSwitch = e.BlocksOtherwise;
            (e.Kind, e.Router, e.RouterPolicy, e.RouterTunnel, e.Fallback) = (ExitKind.Tunnels, null, null, null, null);
            e.Missing.RemoveAll(m => m.Kind == Missing.Router);
            // What is still missing blocks already, only here.
            if (strict && e.Missing.Count == 0) e.KillSwitch = true;
        }
    }

    /// What a policy does in the profile. null: off; "": on, through the exit it had.
    public static void SetWay(this Profile profile, string? exit, Policy p)
    {
        if (exit is null)
        {
            profile.Policies.Remove(p.Id);
            return;
        }
        if (!profile.Policies.Contains(p.Id)) profile.Policies.Add(p.Id);
        if (exit.Length > 0) profile.SetExit(p.Id, exit == p.Exit ? null : exit);
    }

    public static PolicyExits WaysOf(this ClientConfig c, int policy)
    {
        var way = new PolicyExits { Known = [.. c.Profiles.Select(p => p.Id)] };
        foreach (var p in c.Profiles)
        {
            if (p.Policies.Contains(policy)) way.Profiles.Add(p.Id);
            if (p.Exits?.GetValueOrDefault(policy) is { Length: > 0 } other) way.Other[p.Id] = other;
        }
        return way;
    }

    /// Writes where a policy is on and its exits; its own is in the policy.
    /// Profiles made since way was read stay as they are.
    public static void SetWays(this ClientConfig c, PolicyExits way, int policy)
    {
        if (c.Policies.Find(p => p.Id == policy) is not { } own) return;
        c.SetOn(way, policy);
        if (own.From is not null) return;
        foreach (var p in c.Profiles.Where(p => way.Known?.Contains(p.Id) != false)) p.SetExit(policy, way.Other.TryGetValue(p.Id, out var other) && other != own.Exit ? other : null);
    }

    /// Gives a profile from its editor, which opened before the settings went
    /// by exits, what was made of it since. linked: the routers it had then;
    /// gives back those of them that have a profile of their own now.
    public static List<string> TakeMade(this ClientConfig c, Profile profile, List<string> linked)
    {
        if (c.UseExits != true || c.Profiles.Find(p => p.Id == profile.Id) is not { } now) return [];
        (profile.Exits, profile.Extra) = (now.Exits, now.Extra);
        return [.. linked.Where(key => c.Profiles.Exists(p => p.Id != profile.Id && p.Routers?.Contains(key) == true))];
    }

    private static void SetOn(this ClientConfig c, PolicyExits way, int policy) =>
        c.SetProfilesOf(policy, way.Profiles.Concat(c.Profiles.Where(p => way.Known?.Contains(p.Id) == false && p.Policies.Contains(policy)).Select(p => p.Id)).ToList());

    /// Puts a policy from its editor in. Without an exit in the editor it
    /// keeps those that were made while that was open.
    public static void Put(this ClientConfig c, Policy policy, PolicyExits way)
    {
        var old = c.Policies.Find(p => p.Id == policy.Id)?.Exit;
        var made = policy.From is null && string.IsNullOrEmpty(policy.Exit) ? old : null;
        // Where it went by its own exit in a profile that came meanwhile, it
        // goes on that way.
        if (!string.IsNullOrEmpty(old))
            foreach (var p in c.Profiles.Where(p => way.Known?.Contains(p.Id) == false && p.Policies.Contains(policy.Id) && string.IsNullOrEmpty(p.Exits?.GetValueOrDefault(policy.Id))))
                p.SetExit(policy.Id, old);
        if (!string.IsNullOrEmpty(made)) policy.Exit = made;
        c.Put(policy);
        if (string.IsNullOrEmpty(made)) c.SetWays(way, policy.Id);
        else c.SetOn(way, policy.Id);
    }

    /// A switch or an exit of the profile table; profile null: while none runs.
    public static void SetWay(this ClientConfig c, string? exit, int policy, int? profileId)
    {
        if (c.Policies.Find(p => p.Id == policy) is not { } own) return;
        if (c.Profiles.Find(p => p.Id == profileId) is { } profile)
        {
            profile.SetWay(exit, own);
            return;
        }
        var way = c.WaysOf(policy);
        if (string.IsNullOrEmpty(exit)) way.Switch(exit is not null, own, null);
        else way.Choose(exit, own, null);
        c.SetWays(way, policy);
    }
}
