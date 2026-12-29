using System.Text.Json.Serialization;

namespace SnakeKit;

/// The way connections take, server by server (snake-core
/// daemon/path.go), this device not among them. The helper words Text and
/// the notes. The same as mac/Sources/SnakeKit/Path.swift.
public sealed class NetworkPath
{
    [JsonPropertyName("text")] public string Text { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("hops")] public List<PathHop> Hops { get; set => field = value ?? []; } = [];

    /// The query of the helper's call: a policy's connections, those
    /// through an exit, or what comes after a tunnel's server.
    public static string OfPolicy(int id) => $"policy={id}";
    public static string OfExit(string id) => "exit=" + Uri.EscapeDataString(id);
    public static string OfTunnel(string id) => "tunnel=" + Uri.EscapeDataString(id);
}

public sealed class PathHop
{
    /// router, server (a snakey one), wireguard or openvpn.
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    /// passed, skipped or straight.
    [JsonPropertyName("state")] public string State { get; set; } = "";
    /// How long an answer takes, in milliseconds.
    [JsonPropertyName("ms")] public double? Ms { get; set; }
    /// The snakey protocol of the session with it.
    [JsonPropertyName("protocol")] public string? Protocol { get; set; }
    /// Fast hop could skip it.
    [JsonPropertyName("can_skip")] public bool CanSkip { get; set; }
    [JsonPropertyName("notes")] public List<string> Notes { get; set => field = value ?? []; } = [];

    [JsonIgnore] public bool IsSkipped => State == "skipped";
    /// This device is connected to it past the servers before it.
    [JsonIgnore] public bool IsStraight => State == "straight";

    /// The line under its name.
    [JsonIgnore]
    public string StateText
    {
        get
        {
            var parts = new List<string> { State switch { "skipped" => Tr.T("Skipped"), "straight" => Tr.T("Connected straight to it"), _ => Tr.T("Traffic goes through it") } };
            if (Ms is { } ms) parts.Add(Tr.F($"{Math.Max(1, (int)Math.Round(ms))} ms"));
            if (!string.IsNullOrEmpty(Protocol)) parts.Add(Protocol.ControlsShown());
            if (CanSkip) parts.Add(Tr.T("can be skipped"));
            return string.Join(" \u00b7 ", parts);
        }
    }
}
