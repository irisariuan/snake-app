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

    /// Removes a profile and what points at it.
    public static void RemoveProfile(this ClientConfig c, int id)
    {
        c.Profiles.RemoveAll(p => p.Id == id);
        if (c.DefaultProfile == id) c.DefaultProfile = null;
        if (c.ProfilePick == id) c.ProfilePick = null;
    }

    public static Policy NewPolicy(this ClientConfig c) => new() { Id = c.NextPolicyId(), Name = "", KillSwitch = true };

    public static Folder? FolderOf(this ClientConfig c, Policy p) =>
        string.IsNullOrEmpty(p.Folder) ? null : c.Folders.FirstOrDefault(f => f.Name == p.Folder);

    /// The kill switch as the policy routes: its own, else its folder's, else the global one, else off.
    public static bool KillSwitchOf(this ClientConfig c, Policy p) =>
        p.KillSwitch ?? c.FolderOf(p)?.KillSwitch ?? c.Global?.KillSwitch ?? false;

    /// The tunnels as the policy routes: its own list, else its folder's, else the global one.
    public static List<string> TunnelsOf(this ClientConfig c, Policy p) =>
        p.Tunnels.Count > 0 ? p.Tunnels : c.FolderOf(p)?.Tunnels is { Count: > 0 } f ? f : c.Global?.Tunnels ?? [];

    /// Leak protection as the policy routes: policy over folder over global.
    public static Leak LeakOf(this ClientConfig c, Policy p) =>
        (p.Leak ?? new Leak()).Over((c.FolderOf(p)?.Leak ?? new Leak()).Over(c.Global?.Leak));

    /// What a policy's settings would be without its own values: its folder over global.
    public static (bool kill, Leak leak, List<string> tunnels) Inherited(this ClientConfig c, string? folder)
    {
        var f = string.IsNullOrEmpty(folder) ? null : c.Folders.FirstOrDefault(x => x.Name == folder);
        return (f?.KillSwitch ?? c.Global?.KillSwitch ?? false,
            (f?.Leak ?? new Leak()).Over(c.Global?.Leak),
            f?.Tunnels is { Count: > 0 } t ? t : c.Global?.Tunnels ?? []);
    }

    /// True when the policy is on and its folder is not turned off.
    public static bool IsOn(this ClientConfig c, Policy p) => p.Enabled && c.FolderOf(p)?.Off != true;

    /// Folder names in the order of the list: the folders as saved, then
    /// names only policies carry.
    public static List<string> FolderNames(this ClientConfig c) =>
        c.Folders.Select(f => f.Name).Concat(c.Policies.Select(p => p.Folder ?? "")).Where(n => n.Length > 0).Distinct().ToList();

    /// Puts a policy in the list. The list order decides (first match
    /// wins), and a folder's policies stay next to each other: a policy
    /// that enters a folder goes after that folder's last policy.
    public static void Put(this ClientConfig c, Policy p)
    {
        var at = c.Policies.FindIndex(x => x.Id == p.Id);
        var moved = at < 0 || (c.Policies[at].Folder ?? "") != (p.Folder ?? "");
        if (!moved) { c.Policies[at] = p; return; }
        if (at >= 0) c.Policies.RemoveAt(at);
        var last = string.IsNullOrEmpty(p.Folder) ? -1 : c.Policies.FindLastIndex(x => x.Folder == p.Folder);
        if (last >= 0) c.Policies.Insert(last + 1, p);
        else if (at >= 0 && at <= c.Policies.Count) c.Policies.Insert(at, p);
        else c.Policies.Add(p);
    }

    /// Whether Move(id, by) can go anywhere: false only at an end of the list.
    public static bool CanMove(this ClientConfig c, int id, int by)
    {
        var i = c.Policies.FindIndex(x => x.Id == id);
        var j = i + by;
        return i >= 0 && j >= 0 && j < c.Policies.Count;
    }

    /// Moves a policy one step up (-1) or down (1); false at an end. Inside
    /// a block (a folder's policies, or policies in none next to each other)
    /// it swaps with its neighbour. At a block's edge it steps over the
    /// edge into the next block and takes that block's folder (or none), so
    /// a policy can be walked into, through and out of a folder. A folder
    /// the person has collapsed (collapsed(name)) is passed in one step:
    /// a policy in no folder jumps over it, one in another folder first
    /// leaves its own. A folder's policies stay next to each other.
    public static bool Move(this ClientConfig c, int id, int by, Func<string, bool>? collapsed = null)
    {
        if (!c.CanMove(id, by)) return false;
        var i = c.Policies.FindIndex(x => x.Id == id);
        var j = i + by;
        var p = c.Policies[i];
        var mine = p.Folder ?? "";
        var next = c.Policies[j].Folder ?? "";
        if (string.Equals(mine, next, StringComparison.Ordinal))
        {
            (c.Policies[i], c.Policies[j]) = (c.Policies[j], c.Policies[i]);
            return true;
        }
        if (next.Length > 0 && collapsed?.Invoke(next) == true)
        {
            if (mine.Length > 0)
            {
                p.Folder = null;
                return true;
            }
            c.Policies.RemoveAt(i);
            var at = by > 0 ? c.Policies.FindLastIndex(x => x.Folder == next) + 1 : c.Policies.FindIndex(x => x.Folder == next);
            c.Policies.Insert(at, p);
            return true;
        }
        p.Folder = next.Length > 0 ? next : null;
        return true;
    }

    /// The first and last list index of a block: the policies of a folder
    /// (all next to each other), or a single policy in no folder.
    private static (int first, int last) BlockAt(ClientConfig c, int i)
    {
        var f = c.Policies[i].Folder ?? "";
        if (f.Length == 0) return (i, i);
        int a = i, b = i;
        while (a > 0 && c.Policies[a - 1].Folder == f) a--;
        while (b < c.Policies.Count - 1 && c.Policies[b + 1].Folder == f) b++;
        return (a, b);
    }

    /// Whether MoveFolder(name, by) can go anywhere.
    public static bool CanMoveFolder(this ClientConfig c, string name, int by)
    {
        var a = c.Policies.FindIndex(p => p.Folder == name);
        if (a < 0) return false;
        var b = c.Policies.FindLastIndex(p => p.Folder == name);
        return by < 0 ? a > 0 : b < c.Policies.Count - 1;
    }

    /// Moves a whole folder one block up (-1) or down (1): past the folder
    /// next to it, or past one policy in no folder. Its policies keep
    /// their order and stay together.
    public static bool MoveFolder(this ClientConfig c, string name, int by)
    {
        if (!c.CanMoveFolder(name, by)) return false;
        var a = c.Policies.FindIndex(p => p.Folder == name);
        var b = c.Policies.FindLastIndex(p => p.Folder == name);
        var mine = c.Policies.GetRange(a, b - a + 1);
        var (na, nb) = BlockAt(c, by < 0 ? a - 1 : b + 1);
        var other = c.Policies.GetRange(na, nb - na + 1);
        var start = Math.Min(a, na);
        c.Policies.RemoveRange(start, mine.Count + other.Count);
        c.Policies.InsertRange(start, by < 0 ? mine.Concat(other) : other.Concat(mine));
        // The saved folder list follows, so folders without policies keep their place too.
        var fi = c.Folders.FindIndex(f => f.Name == name);
        var ofolder = other[0].Folder;
        var oi = ofolder is null ? -1 : c.Folders.FindIndex(f => f.Name == ofolder);
        if (fi >= 0 && oi >= 0) (c.Folders[fi], c.Folders[oi]) = (c.Folders[oi], c.Folders[fi]);
        return true;
    }

    /// Renames a folder everywhere, or with an empty new name takes its policies out and removes it.
    public static void RenameFolder(this ClientConfig c, string from, string to)
    {
        to = to.Trim();
        foreach (var p in c.Policies.Where(p => p.Folder == from)) p.Folder = to.Length == 0 ? null : to;
        if (to.Length == 0) c.Folders.RemoveAll(f => f.Name == from);
        else foreach (var f in c.Folders.Where(f => f.Name == from)) f.Name = to;
    }

    /// Forgets a saved router: its entry and what policies say about it.
    public static void ForgetRouter(this ClientConfig c, string key)
    {
        c.Routers.RemoveAll(r => r.Key == key);
        if (c.Router?.Key == key) c.Router = null;
        foreach (var p in c.Policies)
        {
            p.AtRouters?.Remove(key);
            if (p.Kind == PolicyKind.Via && p.Via == key)
            {
                // With tunnels of its own it uses those; without any it
                // cannot route, so it is kept turned off for the person to finish.
                if (c.TunnelsOf(p).Count > 0) p.Kind = PolicyKind.Tunnel;
                else { p.Kind = PolicyKind.Direct; p.Enabled = false; }
            }
            if (p.OtherRouters?.Via == key) p.OtherRouters = null;
            foreach (var pl in p.AtRouters?.Values.Where(v => v.Via == key).ToList() ?? []) { pl.Action = null; pl.Via = null; }
            p.Tidy();
        }
    }

    public static string RouterName(this ClientConfig c, string? key) =>
        c.Routers.FirstOrDefault(r => r.Key == key)?.Shown ?? "a router that is not saved any more";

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
        var taken = c.Tunnels.Select(t => t.Id).ToHashSet();
        if (!taken.Contains(s)) return s;
        var n = 2;
        while (taken.Contains($"{s}-{n}")) n++;
        return $"{s}-{n}";
    }

    /// Names of the policies that use a tunnel.
    public static List<string> PoliciesUsing(this ClientConfig c, string tunnelId) =>
        c.Policies.Where(p => p.Kind is PolicyKind.Tunnel or PolicyKind.Via && c.TunnelsOf(p).Contains(tunnelId)).Select(p => p.Name).ToList();

    /// Takes a tunnel out of everything that names it.
    public static void RemoveTunnel(this ClientConfig c, string tunnelId)
    {
        c.Tunnels.RemoveAll(x => x.Id == tunnelId);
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
        var type = file.EndsWith(".ovpn", StringComparison.OrdinalIgnoreCase) ? TunnelType.OpenVPN : TunnelType.WireGuard;
        var t = new Tunnel { Id = c.TunnelIdFor(name), Name = c.FreeName(name, type), Type = type, Conf = text };
        c.Tunnels.Add(t);
        return t;
    }
}

/// Text boxes that hold one rule per line.
public static class Lines
{
    public static List<string> Split(string text) =>
        text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries).Select(l => l.Trim()).Where(l => l.Length > 0).ToList();

    public static string Join(IEnumerable<string> lines) => string.Join("\r\n", lines);

    /// "13335, AS15169 32934" gives [13335, 15169, 32934]; null when a part is not a number.
    public static List<int>? Asns(string text)
    {
        var result = new List<int>();
        foreach (var part in text.Split([',', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            var p = part.ToUpperInvariant();
            if (p.StartsWith("AS")) p = p[2..];
            if (!int.TryParse(p, NumberStyles.None, CultureInfo.InvariantCulture, out var n) || n <= 0) return null;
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
        RuleKind.Program => "Program",
        RuleKind.NotProgram => "Not this program",
        RuleKind.Site => "Site",
        RuleKind.Asn => "Network (ASN)",
        RuleKind.Range => "Address range",
        _ => "Rule list",
    };

    /// The kind a typed line most likely is: "AS13335" a network,
    /// "10.0.0.0/8" a range, a path or name:/pid:/id: a program, else a site.
    public static RuleKind Guess(string text)
    {
        var t = text.Trim();
        var lo = t.ToLowerInvariant();
        if (lo.StartsWith("children:")) return RuleKind.Program;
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
        List<int> asns = [];
        foreach (var r in rules)
        {
            var v = r.Value.Trim();
            if (v.Length == 0) continue;
            switch (r.Kind)
            {
                case RuleKind.Program: if (!apps.Contains(v)) apps.Add(v); break;
                case RuleKind.NotProgram: if (!not.Contains(v)) not.Add(v); break;
                case RuleKind.Site: if (!sites.Contains(v)) sites.Add(v); break;
                case RuleKind.Range: if (!ranges.Contains(v)) ranges.Add(v); break;
                case RuleKind.List: if (!lists.Contains(v)) lists.Add(v); break;
                case RuleKind.Asn:
                    var n = Lines.Asns(v);
                    if (n is null || n.Count == 0) return $"\"{v}\" is not a network number. Write a number such as 13335 or AS13335.";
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
public static class AppRules
{
    private const string Prefix = "children:";

    public static bool HasChildren(string rule) => rule.TrimStart().StartsWith(Prefix, StringComparison.OrdinalIgnoreCase);

    /// True when there are rules and every one has the option.
    public static bool AllHaveChildren(IReadOnlyCollection<string> rules) => rules.Count > 0 && rules.All(HasChildren);

    /// Puts the option on every rule, or takes it off.
    public static List<string> SetChildren(IEnumerable<string> rules, bool on) => rules.Select(rule =>
    {
        var bare = rule.Trim();
        if (HasChildren(bare)) bare = bare[Prefix.Length..].Trim();
        return on ? Prefix + bare : bare;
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
    public static string Sentence(string s) => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];

    /// "A", "A" and "B", "A", "B" and "C", each in quotes.
    public static string Quoted(IReadOnlyList<string> names) => names.Count switch
    {
        0 => "",
        1 => $"\u201c{names[0]}\u201d",
        _ => string.Join(", ", names.Take(names.Count - 1).Select(n => $"\u201c{n}\u201d")) + $" and \u201c{names[^1]}\u201d",
    };

    /// "1.2 MB".
    public static string Bytes(ulong n)
    {
        string[] units = ["bytes", "KB", "MB", "GB", "TB"];
        double v = n;
        var i = 0;
        while (v >= 1024 && i < units.Length - 1) { v /= 1024; i++; }
        return i == 0 ? $"{n} bytes" : string.Create(CultureInfo.CurrentCulture, $"{v:0.#} {units[i]}");
    }

    /// "42 seconds ago".
    public static string Ago(DateTimeOffset then, DateTimeOffset now)
    {
        var s = (long)Math.Max(0, (now - then).TotalSeconds);
        if (s < 60) return s == 1 ? "1 second ago" : $"{s} seconds ago";
        if (s < 3600) return s / 60 == 1 ? "1 minute ago" : $"{s / 60} minutes ago";
        if (s < 86400) return s / 3600 == 1 ? "1 hour ago" : $"{s / 3600} hours ago";
        return s / 86400 == 1 ? "1 day ago" : $"{s / 86400} days ago";
    }
}
