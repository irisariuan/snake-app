using System.Globalization;
using System.Text;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// One thing the helper reported (GET /v1/logs).
public sealed class LogLine
{
    /// Larger for a later line, also after the helper started again.
    [JsonPropertyName("seq")] public long Seq { get; set; }
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    [JsonPropertyName("text")] public string Text { get; set; } = "";

    [JsonIgnore] public string Shown => Text.ControlsShown();
}

/// The newest lines of the helper's log, the oldest first.
public sealed class HelperLog
{
    public const int Most = 500;
    private List<LogLine> lines = [];

    public IReadOnlyList<LogLine> Lines => lines;
    /// The line after which to ask for more.
    public long Last => lines.Count > 0 ? lines[^1].Seq : 0;
    /// As text, to send to somebody: the times as numbers, so everybody
    /// reads the same.
    public string Text => string.Join("\n", lines.Select(l => l.Time.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z' ", CultureInfo.InvariantCulture) + l.Shown));

    /// Takes the lines the helper answered to after, unless others came
    /// meanwhile. True when they were added to the ones there, false when
    /// the lines are others now (null: nothing changed).
    public bool? Add(List<LogLine> more, long after)
    {
        if (after != Last || more.Count == 0) return null;
        // A helper whose clock was set back answers from its start.
        var added = more[0].Seq > Last;
        if (!added) lines = [];
        lines.AddRange(more);
        if (lines.Count > Most) lines.RemoveRange(0, lines.Count - Most);
        return added;
    }
}

/// A question for DNS (POST /v1/lookup).
public sealed record LookupQuestion
{
    /// The kinds of record the helper can ask for.
    public static readonly string[] Types = ["A", "AAAA", "HTTPS", "CNAME", "MX", "TXT", "NS", "SOA", "SRV", "PTR", "CAA"];
    /// The way that goes past the tunnels.
    public const string Direct = "direct";

    /// A name, or an address to find the name of.
    [JsonPropertyName("name")] public string Name { get; init; } = "";
    [JsonPropertyName("type")] public string Type { get; init; } = "A";
    /// "": where the policies send it; Direct; or a tunnel's id.
    [JsonPropertyName("via")] public string Via { get; init; } = "";
    /// The DNS server's address; "": the network's, or the tunnel's own.
    [JsonPropertyName("server")] public string Server { get; init; } = "";

    /// What the choice of way means, before it is asked.
    [JsonIgnore]
    public string Footer => Via switch
    {
        "" => Tr.T("Asked as a program Snake does not know would ask: rules for single apps do not count. So a name can go out directly here that goes through a tunnel from the app itself."),
        Direct => Tr.T("Sent past your tunnels: the network and its DNS server see the name."),
        _ => Tr.T("Sent through this tunnel only."),
    };

    /// Without what was typed around the name: a pasted link asks for its
    /// site, and a name in other letters for the form DNS knows.
    [JsonIgnore] public LookupQuestion Trimmed => this with { Name = Host(Name.Trim()), Server = Server.Trim() };

    private static string Host(string typed)
    {
        var name = typed;
        var scheme = name.IndexOf("://", StringComparison.Ordinal);
        if (scheme >= 0) name = name[(scheme + 3)..];
        // A part of a network's reverse zone has a "/" in its name (RFC 2317).
        else if (name.TrimEnd('.').EndsWith(".arpa", StringComparison.OrdinalIgnoreCase)) return name;
        var end = name.IndexOfAny(['/', '?', '#']);
        if (end >= 0) name = name[..end];
        name = name[(name.LastIndexOf('@') + 1)..];
        if (name.StartsWith('[') && name.IndexOf(']') is var close and > 0) name = name[1..close];
        // One colon: a port. An IPv6 address has more.
        else if (name.Split(':') is [var host, var port] && port.All(char.IsAsciiDigit)) name = host;
        if (Ascii.IsValid(name)) return name;
        try { return new IdnMapping { AllowUnassigned = true }.GetAscii(name); }
        catch (ArgumentException) { return name; }
    }
}

/// What DNS answered.
public sealed class LookupAnswer
{
    public sealed class Entry
    {
        /// "answer" or "authority" (who to ask instead).
        [JsonPropertyName("section")] public string Section { get; set; } = "";
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("type")] public string Type { get; set; } = "";
        [JsonPropertyName("ttl")] public long Ttl { get; set; }
        [JsonPropertyName("data")] public string Data { get; set; } = "";

        [JsonIgnore] public string Title => $"{Type}  {Data.ControlsShown()}";
        /// Whose it is and how long it may be kept.
        [JsonIgnore] public string Detail => Name.ControlsShown() + " \u00b7 " + Tr.F($"keep {Ttl} s");
    }

    [JsonPropertyName("server")] public string? Server { get; set; }
    /// Direct, a tunnel's id, "block" when Snake answered it itself, or ""
    /// when it could not be sent.
    [JsonPropertyName("via")] public string? Via { get; set; }
    [JsonPropertyName("policy_name")] public string? PolicyName { get; set; }
    [JsonPropertyName("rcode")] public string? Rcode { get; set; }
    [JsonPropertyName("took_ms")] public double TookMs { get; set; }
    [JsonPropertyName("records")] public List<Entry> Records { get; set => field = value ?? []; } = [];
    /// There is more than Records holds, or a part that cannot be read.
    [JsonPropertyName("cut")] public bool Cut { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }

    /// The records that answer the question, and those that say which
    /// server knows the names there.
    [JsonIgnore] public List<Entry> Answers => Records.FindAll(r => r.Section == "answer");
    [JsonIgnore] public List<Entry> Others => Records.FindAll(r => r.Section != "answer");

    /// Why there are none, for the person; null when there are.
    [JsonIgnore]
    public string? Problem => Rcode switch
    {
        _ when !string.IsNullOrEmpty(Error) => Format.Sentence(Error),
        "NXDOMAIN" when Via == "block" => Tr.T("Snake itself answered that there is no such name."),
        null or "" or "NOERROR" => Answers.Count > 0 ? null : Cut ? Tr.T("The answer could not be read.") : Tr.T("The name exists, but it has no record of this type."),
        "NXDOMAIN" => Tr.T("There is no such name."),
        "SERVFAIL" => Tr.T("The DNS server could not find it out."),
        "REFUSED" => Tr.T("The DNS server refused to answer."),
        var code => Tr.F($"The DNS server answered {code}."),
    };

    /// Which way the question went, for the person.
    public string Way(Func<string, string> tunnelName)
    {
        var parts = new List<string>
        {
            Via switch
            {
                null or "" => Tr.T("Not sent"),
                "block" => Tr.T("Answered by Snake itself"),
                LookupQuestion.Direct => Tr.T("Sent directly"),
                var id => Tr.F($"Sent through \u201c{tunnelName(id)}\u201d"),
            },
        };
        if (!string.IsNullOrEmpty(Server) && !string.IsNullOrEmpty(Via)) parts.Add(Tr.F($"DNS server {Server}"));
        if (!string.IsNullOrEmpty(PolicyName)) parts.Add(Tr.F($"policy \u201c{PolicyName}\u201d"));
        if (TookMs > 0) parts.Add(Tr.F($"{Math.Round(TookMs, MidpointRounding.AwayFromZero)} ms"));
        return string.Join(" \u00b7 ", parts);
    }
}

public static class ShownText
{
    /// Line breaks and other characters that do not show, written out:
    /// part of such a text can come from elsewhere.
    public static string ControlsShown(this string text)
    {
        static bool Odd(Rune r) => Rune.GetUnicodeCategory(r) switch
        {
            // What joins emoji, and letters of Persian, belongs to the text.
            UnicodeCategory.Format => r.Value is not (0x200C or 0x200D),
            UnicodeCategory.Control or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator => true,
            _ => false,
        };
        if (!text.EnumerateRunes().Any(Odd)) return text;
        return string.Concat(text.EnumerateRunes().Select(r => Odd(r) ? $"\\u{{{r.Value:x}}}" : r.ToString()));
    }
}
