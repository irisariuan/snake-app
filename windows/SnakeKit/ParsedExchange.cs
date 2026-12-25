using System.Text.Json.Serialization;

namespace SnakeKit;

/// What to draw of a request and its answer (snake-core shared/parsed). The
/// helper has written out what does not show.
public sealed class ParsedExchange
{
    public sealed class Field
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("value")] public string? Value { get; set; }
        /// What a header's value consists of (cookies), if it is a list.
        [JsonPropertyName("parts")] public List<Field> Parts { get; set => field = value ?? []; } = [];
    }

    public sealed class Run
    {
        /// How to colour it; words of a newer helper stay uncoloured.
        [JsonPropertyName("kind")] public string? Kind { get; set; }
        [JsonPropertyName("text")] public string Text { get; set; } = "";

        /// The colour (0xRRGGBB), the same in every app; null: as usual.
        public uint? Colour(bool dark) => Kind switch
        {
            "key" => dark ? 0x79C0FFu : 0x0550AEu,
            "string" => dark ? 0x7EE787u : 0x116329u,
            "number" => dark ? 0xFFA657u : 0x953800u,
            "word" => dark ? 0xD2A8FFu : 0x8250DFu,
            "comment" => dark ? 0x9198A1u : 0x59636Eu,
            "tag" => dark ? 0xFF9BCEu : 0xA0306Bu,
            _ => null,
        };
    }

    public sealed class Body
    {
        public const string Text = "text", Form = "form", Image = "image", LeftOut = "left_out";

        /// One of the above.
        [JsonPropertyName("kind")] public string Kind { get; set; } = "";
        [JsonPropertyName("format")] public string? Format { get; set; }
        [JsonPropertyName("blocks")] public List<List<Run>> Blocks { get; set => field = value ?? []; } = [];
        [JsonPropertyName("fields")] public List<Field> Fields { get; set => field = value ?? []; } = [];
        [JsonPropertyName("data")] public byte[] Data { get; set => field = value ?? []; } = [];
        [JsonPropertyName("raw")] public List<string> Raw { get; set => field = value ?? []; } = [];
        [JsonPropertyName("cut")] public bool Cut { get; set; }
    }

    [JsonPropertyName("query")] public List<Field> Query { get; set => field = value ?? []; } = [];
    [JsonPropertyName("req_headers")] public List<Field> RequestHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("resp_headers")] public List<Field> AnswerHeaders { get; set => field = value ?? []; } = [];
    [JsonPropertyName("req_body")] public Body? RequestBody { get; set; }
    [JsonPropertyName("resp_body")] public Body? AnswerBody { get; set; }
    /// What rules, extensions or the person changed of it.
    [JsonPropertyName("changes")] public List<MessageChange> Changes { get; set => field = value ?? []; } = [];

    /// A block of a text to be drawn: its last line break would show as an
    /// empty line.
    public static string WithoutLastBreak(string s) => s.EndsWith('\n') ? s[..^1] : s;
}
