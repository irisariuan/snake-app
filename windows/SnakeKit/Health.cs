using System.Globalization;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// What the helper's checks of a tunnel found (snake-core
/// daemon/health.go). The same as mac/Sources/SnakeKit/Health.swift.
public sealed class TunnelHealth
{
    [JsonPropertyName("ok")] public bool Ok { get; set; }
    /// So many checks in a row got no answer that a policy's other tunnels
    /// go first.
    [JsonPropertyName("down")] public bool Down { get; set; }
    /// Why the last check got no answer.
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// How long an answer takes, in milliseconds.
    [JsonPropertyName("rtt_ms")] public double? RttMs { get; set; }
    /// How fast downloads through it are, in Mbit/s, while a policy goes by
    /// that.
    [JsonPropertyName("mbps")] public double? Mbps { get; set; }
    /// How the internet sees the tunnel's connections: the address, and
    /// the country's code of two letters.
    [JsonPropertyName("exit_ip")] public string? ExitIp { get; set; }
    [JsonPropertyName("country")] public string? Country { get; set; }
    [JsonPropertyName("country_error")] public string? CountryError { get; set; }

    /// One line for the tunnel's row, "" when there is nothing to say.
    [JsonIgnore]
    public string Text
    {
        get
        {
            if (!string.IsNullOrEmpty(Error))
                // No fault: it leads to its server's own network alone.
                return Error == "the tunnel does not lead to the internet" ? Format.Sentence(Error)
                    : Down ? Tr.F($"Nothing answers through it: {Tr.Said(Error)}") : Tr.F($"No answer to the last check: {Tr.Said(Error)}");
            var parts = new List<string>();
            if (RttMs is { } rtt) parts.Add(Tr.F($"Answers in {Math.Max(1, (int)Math.Round(rtt))} ms"));
            if (Mbps is > 0 and var mbps)
            {
                var shown = Math.Max(mbps, 0.1).ToString(mbps < 9.95 ? "0.0" : "0", CultureInfo.CurrentCulture);
                parts.Add(Tr.F($"downloads at {shown} Mbit/s"));
            }
            if (!string.IsNullOrEmpty(Country)) parts.Add(Tr.F($"comes out in {Countries.Name(Country)}") + (string.IsNullOrEmpty(ExitIp) ? "" : $" ({ExitIp})"));
            else if (!string.IsNullOrEmpty(CountryError)) parts.Add(Tr.T("country not known"));
            return string.Join(" \u00b7 ", parts);
        }
    }
}

/// Countries by their codes of two letters.
public static class Countries
{
    /// A country's name in the language of the app. .NET has only the
    /// English one and the country's own, so the app sets this to Windows'.
    public static Func<string, string?>? SystemName { get; set; }

    /// Its name, or the code itself where the system does not know it.
    public static string Name(string code)
    {
        try
        {
            return SystemName?.Invoke(code) is { Length: > 0 } name ? name : new RegionInfo(code).EnglishName;
        }
        catch (ArgumentException) { return code; }
    }

    /// All there are to choose from, by name. keeping is in it even if the
    /// system does not know it.
    public static List<(string Code, string Name)> All(string? keeping = null) =>
        string.IsNullOrEmpty(keeping) || known.Value.Any(c => c.Code == keeping) ? known.Value : [.. known.Value, (keeping, Name(keeping))];

    /// Finding them takes a while: once.
    private static readonly Lazy<List<(string Code, string Name)>> known = new(() =>
        CultureInfo.GetCultures(CultureTypes.SpecificCultures).Select(CodeOf).OfType<string>().Distinct()
            .Select(c => (Code: c, Name: Name(c))).OrderBy(c => c.Name, StringComparer.CurrentCulture).ToList());

    private static string? CodeOf(CultureInfo culture)
    {
        try
        {
            var code = new RegionInfo(culture.Name).TwoLetterISORegionName;
            return code.Length == 2 && code.All(char.IsAsciiLetterUpper) ? code : null;
        }
        catch (ArgumentException) { return null; }
    }
}
