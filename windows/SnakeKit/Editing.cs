using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace SnakeKit;

/// Helpers for editing a configuration.
public static class Editing
{
    public static int NextPolicyId(this ClientConfig c) => c.Policies.Count == 0 ? 1 : c.Policies.Max(p => p.Id) + 1;

    /// A new policy: the kill switch is on unless the person turns it off.
    public static Policy NewPolicy(this ClientConfig c) => new() { Id = c.NextPolicyId(), Name = "", KillSwitch = true };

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
        c.Policies.Where(p => p.Tunnels.Contains(tunnelId)).Select(p => p.Name).ToList();

    /// Adds a tunnel from a profile file: .ovpn is OpenVPN, anything
    /// else (.conf) WireGuard.
    public static Tunnel AddTunnel(this ClientConfig c, string fileName, string text)
    {
        var file = AppInfo.NameOf(fileName);
        var dot = file.LastIndexOf('.');
        var name = dot > 0 ? file[..dot] : file;
        var type = file.EndsWith(".ovpn", StringComparison.OrdinalIgnoreCase) ? TunnelType.OpenVPN : TunnelType.WireGuard;
        var t = new Tunnel { Id = c.TunnelIdFor(name), Name = name, Type = type, Conf = text };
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

public static class Format
{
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
