using System.Net.Http;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// The colours of code (JavaScript, JSON, HTML, CSS...), as the helper found
/// them: no app reads these languages itself. Each part counts from the start
/// of the text, in UTF-16 units.
public sealed class CodeColours
{
    public const string Script = "text/javascript";

    [JsonPropertyName("parts")] public List<RulePart> Parts { get; set => field = value ?? []; } = [];

    /// A colour (0xRRGGBB), the same in every app; null: as the other text,
    /// also for a kind that a newer helper has.
    public static uint? Rgb(string? kind, bool dark) => kind switch
    {
        "key" => dark ? 0x79C0FFu : 0x0550AEu,
        "string" => dark ? 0x7EE787u : 0x116329u,
        "number" => dark ? 0xFFA657u : 0x953800u,
        "word" => dark ? 0xD2A8FFu : 0x8250DFu,
        "comment" => dark ? 0x9198A1u : 0x59636Eu,
        "tag" => dark ? 0xFF9BCEu : 0xA0306Bu,
        "call" => dark ? 0x76E3EAu : 0x1B7C83u,
        _ => null,
    };

    /// The parts that fit a text of this length, each after the one before.
    public static IEnumerable<RulePart> Fitting(IEnumerable<RulePart> parts, int length)
    {
        var at = 0;
        foreach (var p in parts)
        {
            if (p.Start < at || p.Len <= 0 || p.Len > length - p.Start) continue;
            at = p.Start + p.Len;
            yield return p;
        }
    }

    /// All that decides how a text is painted, as one number.
    public static int Look(IEnumerable<RulePart> parts, bool dark)
    {
        var all = new HashCode();
        all.Add(dark);
        foreach (var p in parts) all.Add((p.Start, p.Len, p.Kind));
        return all.ToHashCode();
    }

    /// The content type of a body, for its colours, from its headers, each
    /// "Name: value"; "": not known.
    public static string Type(string headers, string? format = null)
    {
        // The text that stands for Protobuf has the strings and numbers of JSON.
        if (format == "protobuf") return "application/json";
        foreach (var line in headers.Split('\r', '\n'))
            if (line.Split(':', 2) is [var name, var value] && name.Trim().Equals("content-type", StringComparison.OrdinalIgnoreCase)) return value.Trim();
        return "";
    }
}

public partial interface IHelperApi
{
    /// The colours of code; type: as in a Content-Type header.
    Task<CodeColours> ColoursAsync(string text, string type, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<CodeColours> ColoursAsync(string text, string type, CancellationToken ct = default) =>
        Call<CodeColours>(HttpMethod.Post, "/v1/colours", Json.Write(new { text, type }), 10, ct);
}
