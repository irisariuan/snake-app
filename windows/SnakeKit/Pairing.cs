using System.Text.Json.Serialization;

namespace SnakeKit;

// Pairing with a snakey server by icons (as on the Mac): the helper finds
// servers that wait for a device on this network and connects; the server
// shows 5 of the person's 64 icons, each in one of 5 colours, and the person
// enters them here. Wrong icons end the server's wait. Then the server's invite and this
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

/// Icons that belong together, as every screen that offers them shows them
/// (snakey-protocol pair.IconGroups; nothing on the wire depends on it).
public sealed record PairingGroup(string Name, int[] Icons)
{
    public static readonly PairingGroup[] All =
    [
        new(Tr.T("Snakes and Faces"), [0, 1, 2, 3, 4, 7, 60, 63]),
        new(Tr.T("Tunnels"), [10, 11, 12, 13, 5, 14, 15, 39]),
        new(Tr.T("Network"), [16, 17, 9, 20, 22, 23, 21, 24]),
        new(Tr.T("Security"), [6, 27, 28, 25, 26, 8, 29, 61]),
        new(Tr.T("Devices"), [30, 31, 34, 33, 35, 36, 32, 37]),
        new(Tr.T("Travel"), [38, 40, 41, 42, 43, 44, 45, 53]),
        new(Tr.T("Status"), [46, 50, 52, 47, 19, 48, 49, 51]),
        new(Tr.T("Things"), [56, 57, 55, 58, 59, 18, 54, 62]),
    ];

    public static PairingGroup? Of(int icon) => All.FirstOrDefault(g => g.Icons.Contains(icon));
}

/// A colour of the icons to enter (0xRRGGBB): of the tile, and of what is
/// drawn on it. Mark: a shape of its own, for people who cannot tell the
/// colours apart; its name is the colour's, for screen readers, and like
/// the icons' names always in English, as two devices may show different
/// languages.
public sealed record PairColor(uint Tile, uint Ink, PairingIcon Mark)
{
    private static PairColor Make(string name, uint tile, string path, uint ink = 0xffffff) => new(tile, ink, new(name, [new(PairPaint.NonZero, 0, path)]));

    /// By the number the handshake uses (snakey-protocol pair.ColorNames):
    /// never change the order.
    public static readonly PairColor[] All =
    [
        Make("Red", 0xd63a3a, "M29.44 16C29.44 23.422 23.422 29.44 16 29.44C8.578 29.44 2.56 23.422 2.56 16C2.56 8.578 8.578 2.56 16 2.56C23.422 2.56 29.44 8.578 29.44 16Z"),
        Make("Yellow", 0xf2bd1d, "M16 2.56L30.72 28.8L1.28 28.8Z", 0x2a2200),
        Make("Green", 0x1c8a50, "M3.2 3.2L28.8 3.2L28.8 28.8L3.2 28.8Z"),
        Make("Blue", 0x2a74dc, "M16 0L32 16L16 32L0 16Z"),
        Make("Purple", 0x9250cf, "M10.88 0L21.12 0L21.12 10.88L32 10.88L32 21.12L21.12 21.12L21.12 32L10.88 32L10.88 21.12L0 21.12L0 10.88L10.88 10.88Z"),
    ];

    public static PairColor? Number(int? n) => n is >= 0 && n < All.Length ? All[n.Value] : null;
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
        /// The number of its colour; null: an icon to compare.
        [JsonPropertyName("color")] public int? Color { get; set; }
        /// For screen readers.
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
    /// The icons entered (PairJoin.Enter).
    public static PairAnswer Entered(IReadOnlyList<PairPick> picks) => new(Json.Write(new { entered = picks.Select(p => new { n = p.N, color = p.Color }) }));

    /// What starts a pairing on this computer. "colors" says that this app
    /// can take icons in colours; an older helper ignores it, and the icons
    /// are compared.
    public static string Join(string where, string name) => Json.Write(new { where, name, colors = true });
    /// What makes a server wait for a device, with icons in
    /// colours to enter on it.
    public const string Wait = """{"colors":true}""";
}

/// An icon the person has pressed, in the colour chosen for it (null: icons
/// without colours are asked for).
public sealed record PairPick(int N, int? Color = null)
{
    /// "Red Key", for screen readers.
    public string Name => string.Join(" ", new[] { PairColor.Number(Color)?.Mark.Name, PairingIcons.Number(N)?.Name }.OfType<string>());
}

/// The icons the person has pressed so far, in order; the same icon may
/// come more than once.
public sealed class PairEntry(int count, int? color = null)
{
    /// The icons a server or computer to pair with shows (snakey-protocol
    /// pair.EntryCount).
    public static PairEntry OfServer() => new(5, 0);

    /// How many icons there are to enter.
    public int Count => count;

    /// What the next icon gets; it stays until another is chosen. null: the
    /// icons have no colours.
    public int? Color { get; set; } = color;

    private readonly List<PairPick> picks = [];
    public IReadOnlyList<PairPick> Picks => picks;
    public IReadOnlyList<int> Numbers => [.. picks.Select(p => p.N)];
    public bool IsFull => picks.Count == Count;

    public void Add(int n)
    {
        if (!IsFull && PairingIcons.Number(n) is not null) picks.Add(new(n, Color));
    }

    public void Undo()
    {
        if (picks.Count > 0) picks.RemoveAt(picks.Count - 1);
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
