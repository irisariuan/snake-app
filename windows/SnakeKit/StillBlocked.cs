using System.Text.RegularExpressions;

namespace SnakeKit;

/// Privacy options that reach past the policy that has them. What such a
/// policy refuses (snake-core decide.leak) is refused before its sites are
/// looked at: when it names no programs, for every program, and so also for
/// the policies below it, whose own choice may be to allow it. The policies
/// above it take their connections first and are not affected.
///
/// The other options (name server, plain DNS for browsers, calls) are only
/// about a policy's own traffic. The same in Swift and Kotlin.
public enum WideOption { Dot, Doh, Quic, Ipv6 }

public static partial class StillBlockedText
{
    /// Why an option that is allowed here is blocked all the same, in a
    /// sentence; null: it is not. isOwn: whether the option is this policy's
    /// while a profile runs (null: none does). key: the saved router the
    /// computer is at.
    private static string? StillBlocked(this ClientConfig c, WideOption option, Func<Policy, int?, bool> isOwn, string? key)
    {
        var profile = c.ProfileAt(key).profile?.Id;
        List<Policy> above = [], by = [], hit = [];
        var own = 0;
        var open = true;
        foreach (var p in c.Policies)
        {
            if (isOwn(p, profile))
            {
                own++;
                var reaching = above.Where(b => Reaches(b, p)).ToList();
                if (reaching.Count > 0) hit.Add(p);
                by.AddRange(reaching.Except(by).ToList());
            }
            else if (open && c.BlocksForAll(p, option, profile, key)) above.Add(p);
            // Nothing gets past this one, so none below it counts.
            if (TakesEverything(p) && c.IsOn(p, profile)) open = false;
        }
        if (hit.Count == 0) return null;
        static string Names(List<Policy> list) => string.Join(", ", list.Select(p => $"“{p.Name}”"));
        return hit.Count == own ? Tr.F($"Still blocked because of a policy higher in the list: {Names(by)}")
            : Tr.F($"Still blocked for {Names(hit)} because of a policy higher in the list: {Names(by)}");
    }

    /// For every policy that has the exit while the profile of this place runs.
    public static string? StillBlockedForExit(this ClientConfig c, WideOption option, string exit, string? key) =>
        exit.Length == 0 ? null : c.StillBlocked(option, (p, profile) => c.ExitIdOf(p, profile) == exit, key);

    /// For one followed from a router, which has its own options.
    public static string? StillBlockedForPolicy(this ClientConfig c, WideOption option, int policy, string? key) =>
        c.StillBlocked(option, (p, _) => p.Id == policy, key);

    /// The policy runs, uses a tunnel here and blocks this for every program.
    private static bool BlocksForAll(this ClientConfig c, Policy p, WideOption option, int? profile, string? key)
    {
        if (!c.IsOn(p, profile)) return false;
        var now = c.Effective(p, profile);
        var blocks = option switch
        {
            WideOption.Dot => now.Leak?.BlockDot == true,
            WideOption.Doh => now.Leak?.BlockDoh == true,
            WideOption.Quic => now.Leak?.BlockQuic == true,
            _ => now.Leak?.Ipv6 == Words.Ipv6Block,
        };
        return blocks && c.UsesTunnel(now, key) && c.CoversEveryProgram(p);
    }

    /// Whether the policy (from Effective) sends its traffic through a tunnel
    /// of this computer at a place (the core's Config.PlaceOf).
    private static bool UsesTunnel(this ClientConfig c, Policy p, string? key)
    {
        var (action, via) = (p.Action, p.Via);
        if (key is not null)
        {
            var at = p.AtRouters?.GetValueOrDefault(key) is { IsEmpty: false } there ? there : p.OtherRouters;
            if (at is { IsEmpty: false }) (action, via) = (at.Action, at.Via);
            else if (action is null or "" or Words.Tunnel) return c.Mode != Mode.Connected;
            if (action == Words.Via && via == key) return false;
        }
        return action is null or "" or Words.Tunnel or Words.Via;
    }

    /// Not when it names programs, or has nothing but sites for single ones
    /// (snake-core decide: policy.base).
    private static bool CoversEveryProgram(this ClientConfig c, Policy p)
    {
        if (Covered(p).Any()) return false;
        if (p.AllTraffic == true) return true;
        var lists = c.RuleLists.Where(l => p.Lists.Contains(l.Name)).ToList();
        // Which programs rules in version 2 are for is not read here: only when they name none, or a line stands by itself.
        bool Named(List<string> rules) => Hiss.Is(rules) ? Hiss.NamesApps(rules) : rules.Exists(ForOneProgram().IsMatch);
        if (p.InHiss() && !Named(p.Domains) && !lists.Exists(l => Named(l.Domains))) return true;
        if (p.InHiss()) return Hiss.Plain(p.Domains).Count > 0 || lists.Exists(l => l.Asns.Count > 0 || l.Cidrs.Count > 0 || (l.InHiss() ? Hiss.Plain(l.Domains).Count > 0 : l.Domains.Exists(Acts)));
        static bool Acts(string line) => line.Length > 0 && line[0] is not ('#' or '!') && !ForOneProgram().IsMatch(line);
        if (p.Asns.Count > 0 || p.Domains.Exists(Acts) || p.Cidrs.Exists(Acts)) return true;
        if (lists.Exists(l => l.Asns.Count > 0 || l.Domains.Exists(Acts) || l.Cidrs.Exists(Acts))) return true;
        return p.Apps.Count == 0 && !p.Domains.Exists(ForOneProgram().IsMatch) && !lists.Exists(l => l.Domains.Exists(ForOneProgram().IsMatch));
    }

    /// Without those that it only gives a name ([tag=a;route=false]:).
    private static IEnumerable<string> Covered(Policy p) => p.Apps.Where(a => !OnlyNamed().IsMatch(a));

    /// Every connection of every program.
    private static bool TakesEverything(Policy p) =>
        p.AllTraffic == true && p.AllTrafficRules != true && !Covered(p).Any() && p.ExcludeApps.Count == 0;

    /// Not when it leaves out all the programs the other one is about.
    private static bool Reaches(Policy p, Policy other)
    {
        static string Bare(string app) => Options().Replace(app, "");
        var apps = Covered(other).Select(Bare).ToList();
        return apps.Count == 0 || !apps.TrueForAll(p.ExcludeApps.ConvertAll(Bare).Contains);
    }

    [GeneratedRegex(@"^\s*\[[^\]]*\broute\s*=\s*(false|0)\s*[;,\]]", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex OnlyNamed();

    /// The name a program has for rules ([tag=a]:).
    [GeneratedRegex(@"^\s*\[[^\]]*\]:\s*")]
    private static partial Regex Options();

    /// app[tag=a]:SITE or app:(PROGRAM):SITE.
    [GeneratedRegex(@"^\s*!?app(\[|:\s*\()", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex ForOneProgram();
}
