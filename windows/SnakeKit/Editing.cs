using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace SnakeKit;

/// Helpers for editing a configuration.
public static class Editing
{
    public static int NextPolicyId(this ClientConfig c) => c.Policies.Count == 0 ? 1 : c.Policies.Max(p => p.Id) + 1;

    /// A new policy: the kill switch is on unless the person turns it off.
    public static int NextProfileId(this ClientConfig c) => c.Profiles.Count == 0 ? 1 : c.Profiles.Max(p => p.Id) + 1;

    /// The profile that runs at a place (null key: away from saved
    /// routers), and why; the helper's rule: picked by hand, else the one
    /// linked to that router, else the default. Null: every policy runs.
    public static (Profile? profile, string why) ProfileAt(this ClientConfig c, string? routerKey)
    {
        if (c.Profiles.Count == 0) return (null, "");
        if (c.Profiles.FirstOrDefault(p => p.Id == c.ProfilePick) is { } picked) return (picked, ProfileStatus.Picked);
        if (routerKey is not null && c.Profiles.FirstOrDefault(p => p.Routers?.Contains(routerKey) == true) is { } linked) return (linked, ProfileStatus.Router);
        if (c.Profiles.FirstOrDefault(p => p.Id == c.DefaultProfile) is { } def) return (def, ProfileStatus.Default);
        return (null, "");
    }

    /// Links a router to one profile (or, with null, to none): a router
    /// cannot be linked to two.
    public static void LinkRouter(this ClientConfig c, string key, int? profileId)
    {
        foreach (var p in c.Profiles)
        {
            p.Routers?.Remove(key);
            if (p.Id == profileId) (p.Routers ??= []).Add(key);
            if (p.Routers is { Count: 0 }) p.Routers = null;
        }
    }

    /// Puts a policy in the given profiles and takes it out of the others.
    public static void SetProfilesOf(this ClientConfig c, int policyId, IEnumerable<int> profileIds)
    {
        var want = profileIds.ToHashSet();
        foreach (var p in c.Profiles)
        {
            if (want.Contains(p.Id) && !p.Policies.Contains(policyId)) p.Policies.Add(policyId);
            if (!want.Contains(p.Id)) p.Policies.Remove(policyId);
        }
    }

    /// A policy's on/off belongs to each profile. An older app's
    /// configuration ran a policy only when its own switch was on and its
    /// profile used it: the policies switched off leave every profile
    /// once, so what runs stays the same (as the helper does,
    /// config.validateProfiles).
    public static void AdoptProfileSwitches(this ClientConfig c)
    {
        if (c.ProfileSwitches == true) return;
        var off = c.Policies.Where(p => !p.Enabled).Select(p => p.Id).ToHashSet();
        foreach (var p in c.Profiles) p.Policies.RemoveAll(off.Contains);
        c.ProfileSwitches = true;
    }

    /// A policy's switch in a profile (null: its own switch), folders aside.
    public static bool SwitchOn(this ClientConfig c, int policyId, int? profileId) =>
        c.Profiles.FirstOrDefault(p => p.Id == profileId) is { } prof
            ? prof.Policies.Contains(policyId)
            : c.Policies.FirstOrDefault(p => p.Id == policyId)?.Enabled ?? false;

    /// Turns a policy on or off in a profile (null: its own switch).
    public static void SetSwitch(this ClientConfig c, int policyId, bool on, int? profileId)
    {
        if (c.Profiles.FirstOrDefault(p => p.Id == profileId) is { } prof)
        {
            if (on && !prof.Policies.Contains(policyId)) prof.Policies.Add(policyId);
            if (!on) prof.Policies.Remove(policyId);
        }
        else if (c.Policies.FirstOrDefault(p => p.Id == policyId) is { } pol) pol.Enabled = on;
    }

    /// The saved router whose network this computer is on (null: away).
    public static string? HomeRouterKey(this HelperStatus? s) => s?.Home is { State: HomeStatus.Home, Key: { Length: > 0 } k } ? k : null;

    /// The profile whose switches the policy lists show and change: the
    /// one running now (null: none runs, so each policy's own switch).
    public static int? ShownProfile(this ClientConfig c, HelperStatus? s)
    {
        var id = s?.Profile?.Id ?? c.ProfileAt(s.HomeRouterKey()).profile?.Id;
        return c.Profiles.Any(p => p.Id == id) ? id : null;
    }

    /// Removes a profile and what points at it.
    public static void RemoveProfile(this ClientConfig c, int id)
    {
        c.Profiles.RemoveAll(p => p.Id == id);
        if (c.DefaultProfile == id) c.DefaultProfile = null;
        if (c.ProfilePick == id) c.ProfilePick = null;
    }

    /// A new, empty policy. Its kill switch is on, DNS over TLS and known DNS
    /// over HTTPS are refused so that programs fall back to plain DNS, and
    /// calls go its way. The same in every app and on the router. intercepts: the
    /// sites that need interception are opened by themselves, which only the
    /// computer itself may set.
    public static Policy NewPolicy(this ClientConfig c, bool intercepts = false) =>
        new() { MitmAuto = intercepts, Id = c.NextPolicyId(), Name = "", KillSwitch = true, Leak = Exits.UsualLeak, Exit = c.UseExits == true ? c.UsualExit() : null };

    public static Folder? FolderOf(this ClientConfig c, Policy p) =>
        string.IsNullOrEmpty(p.Folder) ? null : c.Folders.FirstOrDefault(f => f.Name == p.Folder);

    /// Settings from the folders a policy in folder is in, innermost
    /// first winning, over the global ones.
    private static (List<string> tunnels, bool? kill, Leak leak) FromFolders(ClientConfig c, string? folder)
    {
        var tunnels = c.Global?.Tunnels ?? [];
        var kill = c.Global?.KillSwitch;
        var leak = new Leak().Over(c.Global?.Leak);
        // The global settings cannot win over the device-wide mode.
        leak.OwnDot = leak.OwnDoh = leak.DohCanary = null;
        leak = c.Chosen(leak);
        // Outermost first, so inner folders win.
        foreach (var f in Enumerable.Reverse(c.FolderChain(folder)))
        {
            if (f.Tunnels is { Count: > 0 } t) tunnels = t;
            kill = f.KillSwitch ?? kill;
            leak = c.Chosen(f.Leak).Over(leak);
        }
        return (tunnels, kill, leak);
    }

    /// A leak without the encrypted DNS values that a device-wide "for all"
    /// wins over (the core's Config.chosen): they count as not set.
    public static Leak Chosen(this ClientConfig c, Leak? leak)
    {
        var l = new Leak().Over(leak);
        if (c.BlockDot is Words.Always or Words.Never && l.OwnDot != true) l.BlockDot = l.OwnDot = null;
        if (c.BlockDoh is Words.Always or Words.Never && l.OwnDoh != true) l.BlockDoh = l.OwnDoh = null;
        return l;
    }

    /// What the encrypted DNS settings not set in above (from Inherited)
    /// come to.
    public static (bool dot, bool doh, bool canary) DeviceDns(this ClientConfig c, Leak above) =>
        (above.BlockDot ?? c.BlockDot == Words.Always, above.BlockDoh ?? c.BlockDoh == Words.Always, above.DohCanary ?? c.DohCanary != false);

    /// The kill switch as the policy routes: its own, else its folders' (innermost first), else the global one, else off.
    public static bool KillSwitchOf(this ClientConfig c, Policy p) => p.KillSwitch ?? FromFolders(c, p.Folder).kill ?? false;

    /// The tunnels as the policy routes: its own list, else its folders', else the global one.
    public static List<string> TunnelsOf(this ClientConfig c, Policy p) => p.Tunnels.Count > 0 ? p.Tunnels : FromFolders(c, p.Folder).tunnels;

    /// Leak protection as the policy routes: policy over folders over global.
    public static Leak LeakOf(this ClientConfig c, Policy p) => c.Chosen(p.Leak).Over(FromFolders(c, p.Folder).leak);

    /// What something in folder gets from above: its folders (innermost first) over global.
    public static (bool kill, Leak leak, List<string> tunnels) Inherited(this ClientConfig c, string? folder)
    {
        var (t, k, l) = FromFolders(c, folder);
        return (k ?? false, l, t);
    }

    /// True when the policy is on and none of its folders is turned off.
    public static bool IsOn(this ClientConfig c, Policy p) => c.IsOn(p, null);

    /// Whether a policy routes while this profile runs (null: none runs,
    /// so its own switch), and every folder it is in is on.
    public static bool IsOn(this ClientConfig c, Policy p, int? profileId) => c.FolderOn(p) && c.SwitchOn(p.Id, profileId);

    /// Whether every folder a policy is in is on.
    public static bool FolderOn(this ClientConfig c, Policy p) => c.FolderChain(p.Folder).All(f => f.Off != true);

    /// Folder names in the order of the list: the folders as saved, then
    /// names only policies carry.
    public static List<string> FolderNames(this ClientConfig c) =>
        c.Folders.Select(f => f.Name).Concat(c.Policies.Select(p => p.Folder ?? "")).Where(n => n.Length > 0).Distinct().ToList();

    /// The folders a policy can be put in: all but those of routers.
    public static List<string> OpenFolders(this ClientConfig c) =>
        c.FolderNames().Where(n => c.Folders.All(f => f.Name != n || f.From is null)).ToList();

    /// Puts a policy in the list. The list order decides (first match
    /// wins), and what is in a folder stays together: a policy that
    /// enters a folder goes after the last thing in that folder. A folder
    /// name not yet saved becomes a new folder at the end of the list.
    public static void Put(this ClientConfig c, Policy p)
    {
        var to = string.IsNullOrEmpty(p.Folder) ? null : p.Folder;
        if (to is not null && c.Folders.All(f => f.Name != to)) c.Folders.Add(new Folder { Name = to });
        var at = c.Policies.FindIndex(x => x.Id == p.Id);
        var from = at >= 0 ? c.Policies[at].Folder : null;
        if (at >= 0 && (from ?? "") == (to ?? "")) { c.Policies[at] = p; return; }
        // In the list where it was (a new one at the end), then moved.
        p.Folder = from;
        if (at >= 0) c.Policies[at] = p;
        else c.Policies.Add(p);
        if (!c.MoveToEnd(ListRow.OfPolicy(p.Id), to)) p.Folder = to;
        if (to is null && at < 0) c.GroupFolders();
    }

    /// Renames a folder everywhere, or with an empty new name removes it:
    /// what was in it moves up to the folder it was in, keeping its place.
    public static void RenameFolder(this ClientConfig c, string from, string to)
    {
        to = to.Trim();
        if (to.Length > 0)
        {
            foreach (var p in c.Policies.Where(p => p.Folder == from)) p.Folder = to;
            foreach (var f in c.Folders.Where(f => f.Parent == from)) f.Parent = to;
            foreach (var f in c.Folders.Where(f => f.Name == from)) f.Name = to;
            return;
        }
        var t = new PolicyTree(c);
        var row = ListRow.OfFolder(from);
        if (t.Has(row))
        {
            // What it holds goes where its header was, in the folder it was in.
            var up = t.ParentOf(row);
            var at = t.Rows(up).IndexOf(row);
            foreach (var inside in t.Rows(from).ToList()) t.Move(inside, up, at++);
            t.Move(row, up, int.MaxValue);
            t.Write(c);
        }
        var upName = c.Folders.FirstOrDefault(f => f.Name == from)?.Parent;
        foreach (var p in c.Policies.Where(p => p.Folder == from)) p.Folder = string.IsNullOrEmpty(upName) ? null : upName;
        foreach (var f in c.Folders.Where(f => f.Parent == from)) f.Parent = string.IsNullOrEmpty(upName) ? null : upName;
        c.Folders.RemoveAll(f => f.Name == from);
    }

    /// Forgets a saved router: its entry, and what policies and profiles
    /// say about it (the helper refuses settings that name a router not
    /// saved).
    ///
    /// What went through the router uses the policy's tunnels now. Without
    /// any it is blocked if it was not to leave without a tunnel, else it
    /// goes out directly: as it did while the router could not be reached.
    public static void ForgetRouter(this ClientConfig c, string key)
    {
        c.Routers.RemoveAll(r => r.Key == key);
        if (c.Router?.Key == key) c.Router = null;
        c.LinkRouter(key, null);
        foreach (var p in c.Policies) c.TakeRouterOut(p, key);
        // Its policies stay, as the person's own.
        c.StopFollowing(key, remove: false);
        c.TakeRouterFromExits(key);
    }

    private static void TakeRouterOut(this ClientConfig c, Policy p, string key)
    {
        var tunnels = c.TunnelsOf(p).Count > 0;
        var strict = c.KillSwitchOf(p) || p.ViaFallback == Words.FallbackBlock;
        var instead = tunnels ? Words.Tunnel : strict ? Words.Block : Words.Direct;
        bool Through(Place? pl) => pl?.Action == Words.Via && pl.Via == key;
        var carried = p.AtRouters?.GetValueOrDefault(key)?.Action == Words.RouterPolicy;
        p.AtRouters?.Remove(key);
        var changed = p.Kind == PolicyKind.Via && p.Via == key;
        if (changed)
        {
            p.Action = tunnels ? null : instead;
            // It held at the other routers too, where a policy that uses
            // tunnels would leave it to them.
            if (tunnels && p.OtherRouters is null or { IsEmpty: true }) p.OtherRouters = new Place { Action = Words.Tunnel };
        }
        foreach (var k in p.AtRouters?.Where(e => Through(e.Value)).Select(e => e.Key).ToList() ?? [])
        {
            p.AtRouters![k] = new Place { Action = instead };
            changed = true;
        }
        if (Through(p.OtherRouters))
        {
            p.OtherRouters = new Place { Action = instead };
            changed = true;
        }
        // "Block while the router cannot be reached" is the tunnels' kill switch now.
        if (changed && tunnels && p.ViaFallback == Words.FallbackBlock) p.KillSwitch = true;
        // The router's own policy was all that carried it, and the helper
        // refuses a policy that has no way at all.
        if (p.Kind == PolicyKind.Tunnel && !tunnels && carried && p.OtherRouters?.Action != Words.RouterPolicy &&
            p.AtRouters?.Values.Any(pl => pl.Action == Words.RouterPolicy) != true)
        {
            p.Action = instead;
            if (p.OtherRouters is null or { IsEmpty: true }) p.OtherRouters = new Place { Action = Words.RouterDecides };
        }
        p.Tidy();
    }

    public static string RouterName(this ClientConfig c, string? key) =>
        c.Routers.FirstOrDefault(r => r.Key == key)?.Shown ?? Tr.T("a router that is not saved any more");

    /// A tunnel id from its name: "Tokyo (fast)" gives "tokyo-fast",
    /// with a number added when it is taken.
    public static string TunnelIdFor(this ClientConfig c, string name)
    {
        var slug = new StringBuilder();
        foreach (var ch in name.ToLowerInvariant())
        {
            if (ch is >= 'a' and <= 'z' or >= '0' and <= '9') slug.Append(ch);
            else if (slug.Length > 0 && slug[^1] != '-') slug.Append('-');
        }
        var s = slug.ToString().TrimEnd('-');
        if (s.Length == 0) s = "tunnel";
        // The helper reads these two as the way out without a tunnel and no way at all.
        var taken = c.Tunnels.Select(t => t.Id).Append(Words.Direct).Append(Words.Block).ToHashSet();
        if (!taken.Contains(s)) return s;
        var n = 2;
        while (taken.Contains($"{s}-{n}")) n++;
        return $"{s}-{n}";
    }

    /// Names of the exits, and of the policies without one, whose traffic can
    /// go through a tunnel: by their own list, their folder, the Default page
    /// or a saved router.
    public static List<string> UsersOf(this ClientConfig c, string tunnelId) =>
        [.. c.ExitsThrough(tunnelId).Select(e => e.Name), .. c.Policies.Where(p => c.WaysOf(p).Any(w => w.Contains(tunnelId))).Select(p => p.Name)];

    /// The policies that keep a tunnel from being removed: those that name it,
    /// and those left without any tunnel that is on, at some place, when it
    /// goes. Their traffic would leave unprotected (or be blocked) without a
    /// word: the helper takes the tunnel out of a router by itself. Those with
    /// an exit are not here: ExitsKeeping.
    /// byName: every one of them names it in its own list, and nothing else
    /// leads to it.
    public static (List<string> names, bool byName) PoliciesKeeping(this ClientConfig c, string tunnelId)
    {
        var on = c.Tunnels.Where(t => t.Enabled && t.Id != tunnelId).Select(t => t.Id).ToHashSet();
        var kept = c.Policies.Where(p => c.WaysOf(p).Where(w => w.Contains(tunnelId)).ToList() is { Count: > 0 } ways &&
            (p.Tunnels.Contains(tunnelId) || ways.Any(w => !w.Any(on.Contains)))).ToList();
        return (kept.Select(p => p.Name).ToList(), kept.All(p => p.Tunnels.Contains(tunnelId)) && !c.Routers.Exists(r => r.Tunnel == tunnelId));
    }

    /// The tunnels a policy without an exit goes through, for each place where it uses some.
    private static List<List<string>> WaysOf(this ClientConfig c, Policy p)
    {
        if (!string.IsNullOrEmpty(p.Exit)) return [];
        var own = c.TunnelsOf(p);
        var ways = new List<List<string>>();
        void Add(string? action, string? via)
        {
            if (action == Words.Tunnel) ways.Add(own);
            if (action != Words.Via) return;
            var way = new List<string>();
            if (c.Routers.Find(r => r.Key == via)?.Tunnel is { Length: > 0 } end) way.Add(end);
            if (p.ViaFallback != Words.FallbackBlock) way.AddRange(own);
            ways.Add(way);
        }
        Add(string.IsNullOrEmpty(p.Action) ? Words.Tunnel : p.Action, p.Via);
        Add(p.OtherRouters?.Action, p.OtherRouters?.Via);
        foreach (var (key, pl) in p.AtRouters ?? [])
            // Via the router whose network the device is on is the router's own way.
            if (pl.Via != key) Add(pl.Action, pl.Via);
        return ways;
    }

    /// Takes a tunnel out of everything that names it.
    public static void RemoveTunnel(this ClientConfig c, string tunnelId)
    {
        c.Tunnels.RemoveAll(x => x.Id == tunnelId);
        c.TakeTunnelFromExits(tunnelId);
        foreach (var p in c.Policies) p.Tunnels.Remove(tunnelId);
        foreach (var f in c.Folders) { f.Tunnels?.Remove(tunnelId); f.Tidy(); }
        if (c.Global is not null) { c.Global.Tunnels?.Remove(tunnelId); c.Global.Tidy(); }
        foreach (var r in c.Routers.Where(r => r.Tunnel == tunnelId)) r.Tunnel = null;
        if (c.OtherDns == tunnelId) c.OtherDns = null;
    }

    /// Adds a snakey tunnel from the profile the helper made from an invite.
    public static Tunnel AddSnakey(this ClientConfig c, string name, string conf)
    {
        var t = new Tunnel { Id = c.TunnelIdFor(name), Name = c.FreeName(name, TunnelType.Snakey), Type = TunnelType.Snakey, Conf = conf };
        c.Tunnels.Add(t);
        return t;
    }

    /// Adds a tunnel from a profile file: .ovpn is OpenVPN, anything
    /// else (.conf) WireGuard.
    public static Tunnel AddTunnel(this ClientConfig c, string fileName, string text)
    {
        var file = AppInfo.NameOf(fileName);
        var dot = file.LastIndexOf('.');
        var name = dot > 0 ? file[..dot] : file;
        return c.AddTunnel(name, file.EndsWith(".ovpn", StringComparison.OrdinalIgnoreCase) ? TunnelType.OpenVPN : TunnelType.WireGuard, text);
    }

    /// Adds a tunnel from pasted text: the text says which kind it is.
    public static Tunnel AddPasted(this ClientConfig c, string name, string text) =>
        c.AddTunnel(name.Trim(), TunnelProfile.TypeOf(text), TunnelProfile.Tidied(text));

    private static Tunnel AddTunnel(this ClientConfig c, string name, string type, string text)
    {
        var t = new Tunnel { Id = c.TunnelIdFor(name), Name = c.FreeName(name, type), Type = type, Conf = text };
        c.Tunnels.Add(t);
        return t;
    }
}

/// The text of a WireGuard or OpenVPN file.
public static class TunnelProfile
{
    /// WireGuard's text has an [Interface] section; OpenVPN's has none.
    public static string TypeOf(string text) =>
        Lines.Split(text).Any(l => l.StartsWith("[interface]", StringComparison.OrdinalIgnoreCase)) ? TunnelType.WireGuard : TunnelType.OpenVPN;

    /// Whether text can be a tunnel's: not something else that was on the
    /// clipboard.
    public static bool LooksRight(string text) => TypeOf(text) == TunnelType.WireGuard ||
        Lines.Split(text).Any(l => l.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries) is [var first, _, ..] && first.Equals("remote", StringComparison.OrdinalIgnoreCase));

    /// The text as it is saved: typographic quotes and dashes that came
    /// along are turned back, line ends are plain (a text box has bare
    /// carriage returns), and it ends with one line break.
    public static string Tidied(string text)
    {
        text = text.Replace("\r\n", "\n").Replace('\r', '\n').Replace('\u201C', '"').Replace('\u201D', '"').Replace('\u2018', '\'').Replace('\u2019', '\'')
            .Replace("\u2014", "--").TrimEnd('\n');
        return text.Length > 0 ? text + "\n" : "";
    }
}

/// Text boxes that hold one rule per line.
public static class Lines
{
    public static List<string> Split(string text) =>
        text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries).Select(l => l.Trim()).Where(l => l.Length > 0).ToList();

    public static string Join(IEnumerable<string> lines) => string.Join("\r\n", lines);

    /// "13335, AS15169 32934" gives [13335, 15169, 32934]; null when a part is not a number.
    public static List<long>? Asns(string text)
    {
        var result = new List<long>();
        foreach (var part in text.Split([',', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            var p = part.ToUpperInvariant();
            if (p.StartsWith("AS")) p = p[2..];
            if (!uint.TryParse(p, NumberStyles.None, CultureInfo.InvariantCulture, out var n) || n == 0) return null;
            result.Add(n);
        }
        return result;
    }
}

/// One line of a policy's rule list. A policy keeps its rules in
/// separate lists (programs, excluded programs, names, network numbers,
/// address ranges, rule lists); the editor shows them as one list.
public sealed record Rule(RuleKind Kind, string Value)
{
    /// The words the editor shows for each kind.
    public static string Word(RuleKind k) => k switch
    {
        RuleKind.Program => Tr.T("Program"),
        RuleKind.NotProgram => Tr.T("Not this program"),
        RuleKind.Site => Tr.T("Site"),
        RuleKind.Asn => Tr.T("Network (ASN)"),
        RuleKind.Range => Tr.T("Address range"),
        _ => Tr.T("Rule list"),
    };

    /// The kind a typed line most likely is: "AS13335" a network,
    /// "10.0.0.0/8" a range, a path or name:/pid:/id: a program, else a site.
    public static RuleKind Guess(string text)
    {
        var t = text.Trim();
        var lo = t.ToLowerInvariant();
        if (AppRules.ChildrenEnd(lo) > 0) return RuleKind.Program;
        if (lo.StartsWith("name:") || lo.StartsWith("pid:") || lo.StartsWith("id:") || lo.StartsWith("path:") || lo.StartsWith("folder:") || lo.StartsWith("exact:") || lo.StartsWith("where:")) return RuleKind.Program;
        if (t.StartsWith('/') && !t.StartsWith("//") && !lo.EndsWith('/') && !t.Contains('.') ) return RuleKind.Program;
        if (t.StartsWith(@"\\") || (t.Length >= 3 && t[1] == ':' && (t[2] == '\\' || t[2] == '/'))) return RuleKind.Program;
        if (lo.EndsWith(".exe")) return RuleKind.Program;
        if (lo.StartsWith("as") && lo.Length > 2 && lo[2..].All(char.IsAsciiDigit)) return RuleKind.Asn;
        if (System.Net.IPNetwork.TryParse(t, out _) || System.Net.IPAddress.TryParse(t, out _)) return RuleKind.Range;
        return RuleKind.Site;
    }

    /// The policy's rules as one list, in a fixed order of kinds.
    public static List<Rule> Of(Policy p)
    {
        var all = new List<Rule>();
        all.AddRange(p.Apps.Select(a => new Rule(RuleKind.Program, a)));
        all.AddRange(p.ExcludeApps.Select(a => new Rule(RuleKind.NotProgram, a)));
        all.AddRange(p.Domains.Select(d => new Rule(RuleKind.Site, d)));
        all.AddRange(p.Asns.Select(a => new Rule(RuleKind.Asn, "AS" + a.ToString(CultureInfo.InvariantCulture))));
        all.AddRange(p.Cidrs.Select(r => new Rule(RuleKind.Range, r)));
        all.AddRange(p.Lists.Select(l => new Rule(RuleKind.List, l)));
        return all;
    }

    /// Writes a rule list back into the policy. Returns what is wrong
    /// with the first bad line, null when all were taken.
    public static string? Apply(Policy p, IEnumerable<Rule> rules)
    {
        List<string> apps = [], not = [], sites = [], ranges = [], lists = [];
        List<long> asns = [];
        foreach (var r in rules)
        {
            var v = r.Value.Trim();
            if (v.Length == 0) continue;
            switch (r.Kind)
            {
                case RuleKind.Program: if (!apps.Contains(v)) apps.Add(v); break;
                case RuleKind.NotProgram: if (!not.Contains(v)) not.Add(v); break;
                // Repeats stay: an if: rule may span lines and name a site twice.
                case RuleKind.Site: sites.Add(v); break;
                case RuleKind.Range: if (!ranges.Contains(v)) ranges.Add(v); break;
                case RuleKind.List: if (!lists.Contains(v)) lists.Add(v); break;
                case RuleKind.Asn:
                    var n = Lines.Asns(v);
                    if (n is null || n.Count == 0) return Tr.F($"\"{v}\" is not a network number. Write a number such as 13335 or AS13335.");
                    foreach (var one in n) if (!asns.Contains(one)) asns.Add(one);
                    break;
            }
        }
        (p.Apps, p.ExcludeApps, p.Domains, p.Asns, p.Cidrs, p.Lists) = (apps, not, sites, asns, ranges, lists);
        return null;
    }
}

public enum RuleKind { Program, NotProgram, Site, Asn, Range, List }

/// The children: option of app rules: a rule with it also covers the
/// programs that app starts (a terminal's commands, an editor's tools).
/// children[depth=2]: goes only that many steps down.
public static class AppRules
{
    private const string Prefix = "children:";

    /// The length of the children: or children[...]: a rule starts with, or
    /// 0 when it has none (as config.ChildrenEnd in the core).
    public static int ChildrenEnd(string rule)
    {
        const string word = "children";
        if (rule.Length <= word.Length || !rule.StartsWith(word, StringComparison.OrdinalIgnoreCase)) return 0;
        if (rule[word.Length] == ':') return Prefix.Length;
        if (rule[word.Length] != '[') return 0;
        var close = rule.IndexOf(']');
        return close > 0 && close + 1 < rule.Length && rule[close + 1] == ':' ? close + 2 : 0;
    }

    public static bool HasChildren(string rule) => ChildrenEnd(rule.TrimStart()) > 0;

    /// True when there are rules and every one has the option.
    public static bool AllHaveChildren(IReadOnlyCollection<string> rules) => rules.Count > 0 && rules.All(HasChildren);

    /// Puts the option on every rule, or takes it off. A rule that has it
    /// already keeps its depth.
    public static List<string> SetChildren(IEnumerable<string> rules, bool on) => rules.Select(rule =>
    {
        var bare = rule.Trim();
        var end = ChildrenEnd(bare);
        var word = end > Prefix.Length ? bare[..end] : Prefix;
        bare = bare[end..].Trim();
        return on ? word + bare : bare;
    }).ToList();
}

/// Whether the installed helper is the one this app carries. The helper
/// reports the SHA-256 of its own program file; install copies the file
/// byte for byte.
public static class HelperUpdate
{
    public static string? BuildOf(string file)
    {
        try
        {
            using var f = File.OpenRead(file);
            return Convert.ToHexStringLower(SHA256.HashData(f));
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    public static bool Needed(HelperStatus? running, string? bundled)
    {
        if (running is null || bundled is null) return false;
        if (string.IsNullOrEmpty(running.Build)) return true;
        return !running.Build.Equals(bundled, StringComparison.OrdinalIgnoreCase);
    }
}

/// Tunnel names: no two tunnels of one type share a name (case and
/// surrounding spaces do not count), as the helper's Validate demands.
public static class TunnelNames
{
    private static string Key(string n) => n.Trim().ToLowerInvariant();

    /// "Name (Type)" of the tunnel with this id; the id itself when unknown.
    public static string TunnelLabel(this ClientConfig c, string id) =>
        c.Tunnels.FirstOrDefault(t => t.Id == id)?.Label ?? id;

    /// The other tunnel of this type with this name, if any.
    public static Tunnel? NameTaken(this ClientConfig c, string name, string type, string? exceptId = null) =>
        Key(name).Length == 0 ? null : c.Tunnels.FirstOrDefault(t => t.Id != exceptId && t.Type == type && Key(t.Name) == Key(name));

    /// The name itself when free for this type, else "Name 2", "Name 3"…
    public static string FreeName(this ClientConfig c, string name, string type, string? exceptId = null)
    {
        name = name.Trim();
        if (c.NameTaken(name, type, exceptId) is null) return name;
        for (var n = 2; ; n++)
            if (c.NameTaken($"{name} {n}", type, exceptId) is null) return $"{name} {n}";
    }
}

public static class Format
{
    /// The helper's reason as a sentence: first letter capital.
    public static string Sentence(string s)
    {
        s = Tr.Said(s);
        return s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];
    }

    /// "A", "A" and "B", "A", "B" and "C", each in quotes.
    public static string Quoted(IReadOnlyList<string> names) => names.Count switch
    {
        0 => "",
        1 => $"\u201c{names[0]}\u201d",
        _ => string.Join(", ", names.Take(names.Count - 1).Select(n => $"\u201c{n}\u201d")) + Tr.F($" and \u201c{names[^1]}\u201d"),
    };

    /// "1.2 MB".
    public static string Bytes(ulong n)
    {
        string[] units = ["bytes", "KB", "MB", "GB", "TB"];
        double v = n;
        var i = 0;
        while (v >= 1024 && i < units.Length - 1) { v /= 1024; i++; }
        return i == 0 ? Tr.F($"{n} bytes") : string.Create(CultureInfo.CurrentCulture, $"{v:0.#} {units[i]}");
    }

    /// "42 seconds ago".
    public static string Ago(DateTimeOffset then, DateTimeOffset now)
    {
        var s = (long)Math.Max(0, (now - then).TotalSeconds);
        if (s < 60) return s == 1 ? Tr.T("1 second ago") : Tr.F($"{s} seconds ago");
        if (s < 3600) return s / 60 == 1 ? Tr.T("1 minute ago") : Tr.F($"{s / 60} minutes ago");
        if (s < 86400) return s / 3600 == 1 ? Tr.T("1 hour ago") : Tr.F($"{s / 3600} hours ago");
        return s / 86400 == 1 ? Tr.T("1 day ago") : Tr.F($"{s / 86400} days ago");
    }
}
