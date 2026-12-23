using System.Text.Json.Serialization;

namespace SnakeKit;

// Pairing with a snakey server by icons (as on the Mac): the helper finds
// servers that wait for a device on this network and connects; the server
// shows 7 of the person's 64 icons, and the person enters them here. Wrong
// icons end the server's wait. Then the server's invite and this
// computer's keys travel over that channel. With an older server or helper
// both show 7 icons, and the person says on both whether they match. The
// helper does the handshake (snake-core snakey/pair.go); the app takes the
// icons and adds the tunnel, as after an invite.

/// How a shape of a pairing icon is painted.
public enum PairPaint { EvenOdd, NonZero, Stroke }

/// One shape: path data (M L C Q Z) in a 32 x 32 box; Width is the line
/// width of a stroke (round caps and joins).
public sealed record PairShape(PairPaint Paint, double Width, string Path)
{
    /// XAML path markup: F0 is the even-odd fill rule, F1 non-zero.
    public string Markup => (Paint == PairPaint.EvenOdd ? "F0 " : "F1 ") + Path;
}

/// One of the 64 icons: the person's own drawing (PairingIconData.cs).
public sealed record PairingIcon(string Name, PairShape[] Shapes);

public static partial class PairingIcons
{
    /// The icon the handshake calls number n (0..63), or null.
    public static PairingIcon? Number(int n) => n >= 0 && n < All.Length ? All[n] : null;
}

/// A server on this network that waits for a device.
public sealed class PairServer
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    /// host:port to connect to.
    [JsonPropertyName("addr")] public string Addr { get; set; } = "";
}

/// A pairing that is connected and waits for the person's answer.
public sealed class PairJoin
{
    public sealed class Icon
    {
        [JsonPropertyName("n")] public int N { get; set; }
        [JsonPropertyName("name")] public string Name { get; set; } = "";
    }

    [JsonPropertyName("id")] public string Id { get; set; } = "";
    /// The person enters the icons the server shows. Otherwise the server
    /// or the helper is older, and the person compares Icons.
    [JsonPropertyName("enter")] public bool Enter { get; set; }
    [JsonPropertyName("icons")] public List<Icon> Icons { get; set => field = value ?? []; } = [];
}

/// The person's answer to a pairing. Body is how the helper reads it.
public sealed record PairAnswer
{
    public string Body { get; }
    private PairAnswer(string body) => Body = body;

    /// The compared icons match.
    public static readonly PairAnswer Match = new("""{"match":true}""");
    /// They differ, or the person stopped: nothing is shared.
    public static readonly PairAnswer Stop = new("""{"match":false}""");
    /// The numbers of the icons entered (PairJoin.Enter).
    public static PairAnswer Icons(IReadOnlyList<int> numbers) => new(Json.Write(new { icons = numbers }));

    /// What starts a pairing on this computer. "enter" says that this app
    /// can take the icons; an older helper ignores it.
    public static string Join(string where, string name) => Json.Write(new { where, name, enter = true });
    /// What makes a server wait for a device, with icons to enter on it.
    public const string Wait = """{"enter":true}""";
}

/// The icons the person has pressed so far, in order; the same icon may
/// come more than once.
public sealed class PairEntry(int count = PairEntry.OfServer)
{
    /// How many icons a server shows (snakey-protocol pair.IconCount).
    public const int OfServer = 7;

    /// How many icons there are to enter.
    public int Count => count;

    private readonly List<int> numbers = [];
    public IReadOnlyList<int> Numbers => numbers;
    public bool IsFull => numbers.Count == Count;

    public void Add(int n)
    {
        if (!IsFull && PairingIcons.Number(n) is not null) numbers.Add(n);
    }

    public void Undo()
    {
        if (numbers.Count > 0) numbers.RemoveAt(numbers.Count - 1);
    }
}

/// How a pairing ended: the tunnel to add, or why not.
public sealed class PairResult
{
    [JsonPropertyName("conf")] public string? Conf { get; set; }
    [JsonPropertyName("pin")] public string? Pin { get; set; }
    [JsonPropertyName("mamba_key")] public string? MambaKey { get; set; }
    /// The name the server lists this device under.
    [JsonPropertyName("listed")] public string? Listed { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }

    /// What to add as a tunnel, when the pairing worked.
    [JsonIgnore]
    public SnakeyImport? Made => Error is null && !string.IsNullOrEmpty(Conf)
        ? new SnakeyImport { Conf = Conf, Pin = Pin ?? "", MambaKey = MambaKey }
        : null;
}

public static partial class Snakey
{
    /// What a server's QR code and "snakey device pair" show.
    public const string PairPrefix = "snakey-pair:";

    /// The address to give the helper from typed or pasted text: a
    /// "snakey-pair:" line as it is, else host or host:port. null: nothing
    /// that could be an address (same rule as the Mac app).
    public static string? PairTarget(string? text) => Target(text, PairPrefix);

    private static string? Target(string? text, string prefix)
    {
        var t = (text ?? "").Trim();
        var at = t.IndexOf(prefix, StringComparison.Ordinal);
        if (at >= 0)
        {
            var rest = new string(t[(at + prefix.Length)..].TakeWhile(c => !char.IsWhiteSpace(c)).ToArray());
            return rest.Length == 0 ? null : prefix + rest;
        }
        if (t.Length == 0 || t.Any(c => char.IsWhiteSpace(c) || c == '/')) return null;
        return t;
    }
}
