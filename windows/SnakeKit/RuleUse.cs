using System.Net;

namespace SnakeKit;

/// A rule of a connection: what it is about ("Firefox", "github.com"), and
/// the rule as a policy keeps it.
public sealed record RecordRule(string Subject, Rule Rule)
{
    /// Its line in the editor's boxes.
    public string Text => Rule.Kind switch { RuleKind.Program => "app:" + Rule.Value, RuleKind.Range => "cidr:" + Rule.Value, _ => Rule.Value };

    /// The same in a box whose rules are in version 2: there an address stands
    /// by itself. (A program goes in the Apps box, which both versions share.)
    public string TextIn(bool hiss) => hiss && Rule.Kind == RuleKind.Range ? Rule.Value : Text;
}

/// What a policy's editor opens with from the Activity page: a connection's
/// rule, added and not saved yet.
public sealed record RuleUse(RecordRule Rule, int? PolicyId, string Name)
{
    /// A new policy goes before this one (its id): the first policy that
    /// matches decides.
    public int? Before { get; init; }
}

/// "Add github.com to…" on the Activity page.
public static class RuleUses
{
    /// The rules that take this connection: its program, its site, its address.
    public static List<RecordRule> Rules(this FlowRecord r)
    {
        var rules = new List<RecordRule>();
        // The program it was made for, not a service of the system working for it.
        var name = r.App.DisplayName;
        var program = r.App.Owners.FirstOrDefault(o => AppInfo.NameOf(o) == name) ?? r.App.Path;
        if (!string.IsNullOrEmpty(program))
        {
            // A Mac app is its bundle.
            var bundle = program.StartsWith('/') ? program.IndexOf(".app/", StringComparison.Ordinal) : -1;
            rules.Add(new(name.Length > 0 ? name : program, new Rule(RuleKind.Program, bundle > 0 ? program[..(bundle + 4)] : program)));
        }
        // "printer" would be a whole top-level domain: policies refuse that.
        if (r.Name is { } site && site.Trim('.').Contains('.')) rules.Add(new(site, new Rule(RuleKind.Site, site)));
        // A lookup's address is the DNS server's.
        if (!r.IsLookup && IPEndPoint.TryParse(r.Dst, out var at))
            rules.Add(new(at.Address.ToString(), new Rule(RuleKind.Range, $"{at.Address}/{at.Address.GetAddressBytes().Length * 8}")));
        return rules;
    }

    /// A policy's rule can change where such a connection goes. Not for what
    /// is refused for all apps. Of a lookup the record can name a later
    /// policy than the one that decides about the connection.
    public static bool CanChangePolicies(this FlowRecord r) => !r.IsLookup && !(r.Verdict.Matched && r.Verdict.Policy is null or 0);

    /// The policies that a connection's rule can be added to, so that they
    /// take connections like it, and only those more. Left out are policies
    /// - that come after the one that takes it now (taker): they are not asked;
    /// - that are off;
    /// - that leave it out: an exception wins over a rule;
    /// - where one more rule would narrow what they take: sites in a policy
    ///   for whole apps, or the other way round;
    /// - that take all traffic, or belong to a router.
    /// all: every rule of the connection, as an exception for its address
    /// counts for its site too.
    public static List<RuleUse> UsesOf(this ClientConfig c, RecordRule rule, List<RecordRule> all, int? taker, int? profile)
    {
        List<Rule> lines = [rule.Rule, .. all.Select(r => r.Rule)];
        return c.Policies.Take(c.FirstTaker(lines, taker, profile))
            .Where(p => p.From is null && p.AllTraffic != true && c.IsOn(p, profile) && !c.Leaves(p, lines)
                && (rule.Rule.Kind == RuleKind.Program ? p.TakesApps() && !p.NarrowsApps() : p.TakesSites()))
            .Select(p => new RuleUse(rule, p.Id, p.Name)).ToList();
    }

    /// A new policy with only this rule.
    public static RuleUse NewUseOf(this ClientConfig c, RecordRule rule, List<RecordRule> all, int? taker, int? profile)
    {
        var at = c.FirstTaker([rule.Rule, .. all.Select(r => r.Rule)], taker, profile);
        return new(rule, null, rule.Subject) { Before = at < c.Policies.Count ? c.Policies[at].Id : null };
    }

    /// Puts a policy that is on the list before another one (its id), so
    /// that it is asked first. In a folder that the other one is not in, it
    /// stays where it is.
    public static void PutBefore(this ClientConfig c, int id, int? before)
    {
        if (before is null || c.Policies.Find(p => p.Id == id) is not { } p || c.Policies.Find(x => x.Id == before) is not { } other || p == other) return;
        var chain = c.FolderChain(other.Folder).Select(f => f.Name).ToList(); // innermost first
        // Before the whole folder that holds the other one, where this one
        // is not in it.
        string? around;
        if (string.IsNullOrEmpty(p.Folder)) around = chain.LastOrDefault();
        else if (chain.IndexOf(p.Folder) is var i and >= 0) around = i > 0 ? chain[i - 1] : null;
        else return;
        c.Policies.Remove(p);
        var at = c.Policies.IndexOf(other);
        if (around is not null) while (at > 0 && c.IsIn(c.Policies[at - 1].Folder, around)) at--;
        c.Policies.Insert(at, p);
        c.GroupFolders();
    }

    /// The place of the policy that takes such a connection now: the one
    /// that took it (taker), or one before it that has got a rule for it since.
    private static int FirstTaker(this ClientConfig c, List<Rule> lines, int? taker, int? profile)
    {
        var i = c.Policies.FindIndex(p => p.Id == taker || (c.IsOn(p, profile) && lines.Any(p.Takes) && !c.Leaves(p, lines)));
        return i < 0 ? c.Policies.Count : i;
    }

    /// The policy, or a rule list it uses, leaves such a connection out.
    private static bool Leaves(this ClientConfig c, Policy p, List<Rule> lines)
    {
        static IEnumerable<string> LeftOut(List<string> rules) => Hiss.Is(rules) ? Hiss.LeftOut(rules) : rules.Where(d => d.StartsWith('!'));
        var exceptions = LeftOut(p.Domains).Concat(p.Lists.SelectMany(n => LeftOut(c.RuleLists.Find(l => l.Name == n)?.Domains ?? []))).ToList();
        return lines.Any(l => p.LeavesOut(l, exceptions));
    }

    /// It takes an app whole: with only rules that leave apps out, one app
    /// would change what it is for.
    private static bool TakesApps(this Policy p) => p.Apps.Any(a => RulesText.OptionsEnd(a) == 0);

    /// It has rules besides its apps, so it does not take them whole.
    private static bool NarrowsApps(this Policy p) => p.RuleCount() + p.Lists.Count > 0;

    /// It has a rule that takes a site or address, and is for all apps: with
    /// only exceptions and commands (drop:, redirect:), one site would change
    /// what it is for.
    private static bool TakesSites(this Policy p) => p.Apps.Count + p.ExcludeApps.Count == 0
        && (p.Asns.Count + p.Lists.Count + p.Cidrs.Count > 0 || (p.InHiss() ? Hiss.Plain(p.Domains).Count > 0 : p.Domains.Any(IsPlainSite)));

    /// The rules that take what they name, whatever the others say.
    private static List<string> Names(this Policy p) => p.InHiss() ? Hiss.Plain(p.Domains) : p.Domains;

    /// One of its rules says that it takes this. Only plain rules are read:
    /// not lists, network numbers and patterns.
    private static bool Takes(this Policy p, Rule line) => line.Kind switch
    {
        RuleKind.Program => !p.NarrowsApps() && p.Apps.Contains(line.Value, StringComparer.OrdinalIgnoreCase),
        RuleKind.Site => p.Apps.Count == 0 && p.Names().Any(d => IsPlainSite(d) && Covers(d, line.Value)),
        RuleKind.Range => p.Apps.Count == 0 && (p.InHiss() ? Hiss.Plain(p.Domains) : p.Cidrs).Any(r => RangeHolds(r, line.Value)),
        _ => false,
    };

    /// It leaves this out, or may: an exception that is no plain name or
    /// address is not read, and counts too.
    private static bool LeavesOut(this Policy p, Rule line, List<string> exceptions)
    {
        if (line.Kind == RuleKind.Program) return p.ExcludeApps.Count > 0;
        return exceptions.Any(rule =>
        {
            var left = rule[1..].Trim();
            foreach (var word in new[] { "cidr:", "ip:" }) if (left.StartsWith(word)) left = left[word.Length..];
            if (Range(left) is not null) return line.Kind == RuleKind.Range && RangeHolds(left, line.Value);
            return !IsPlainSite(left) || (line.Kind == RuleKind.Site && Covers(left, line.Value));
        });
    }

    /// "example.com": a name and nothing else.
    private static bool IsPlainSite(string rule) => rule.Contains('.') && rule.All(c => char.IsLetterOrDigit(c) || c is '-' or '.' or '_');

    /// A name stands for the names under it too.
    private static bool Covers(string rule, string site) =>
        site.Equals(rule, StringComparison.OrdinalIgnoreCase) || site.EndsWith("." + rule, StringComparison.OrdinalIgnoreCase);

    /// Whether an address range holds another one. A bare address is a range
    /// of itself alone.
    public static bool RangeHolds(string outer, string inner)
    {
        if (Range(outer) is not var (a, length) || Range(inner) is not var (b, other) || a.Length != b.Length || length > other) return false;
        return Enumerable.Range(0, length).All(i => (((a[i / 8] ^ b[i / 8]) >> (7 - i % 8)) & 1) == 0);
    }

    private static (byte[] Bytes, int Length)? Range(string s)
    {
        var parts = s.Split('/');
        // "10.1" and "1234" are addresses to TryParse.
        if (parts.Length > 2 || (!parts[0].Contains(':') && parts[0].Count(c => c == '.') != 3) || !IPAddress.TryParse(parts[0], out var ip)) return null;
        var bytes = ip.GetAddressBytes();
        if (parts.Length == 1) return (bytes, bytes.Length * 8);
        return int.TryParse(parts[1], out var n) && n >= 0 && n <= bytes.Length * 8 ? (bytes, n) : null;
    }
}
