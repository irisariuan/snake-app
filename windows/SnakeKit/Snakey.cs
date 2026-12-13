using System.Text.Json;
using System.Text.Json.Nodes;

namespace SnakeKit;

/// The snake family of snakey protocols, by their config names: Mamba
/// ("mamba"), Viper ("quic") and Boa ("ws").
public enum SnakeyProtocol { Mamba, Viper, Boa }

public static class Snakey
{
    public const string InvitePrefix = "snakey-invite:";

    /// The name in the tunnel's settings ("transports" and the block key).
    public static string ConfName(this SnakeyProtocol p) => p switch { SnakeyProtocol.Mamba => "mamba", SnakeyProtocol.Viper => "quic", _ => "ws" };

    public static string Shown(this SnakeyProtocol p) => p.ToString();

    public static string Summary(this SnakeyProtocol p) => p switch
    {
        SnakeyProtocol.Mamba => "plain UDP, smallest overhead",
        SnakeyProtocol.Viper => "HTTP/3 over UDP",
        _ => "WebSocket over TLS, works through a CDN",
    };

    /// Reads a config name or a snake name ("viper" is quic, "boa" is ws).
    public static SnakeyProtocol? Parse(string name) => name.ToLowerInvariant() switch
    {
        "mamba" => SnakeyProtocol.Mamba,
        "quic" or "viper" => SnakeyProtocol.Viper,
        "ws" or "boa" => SnakeyProtocol.Boa,
        _ => null,
    };

    private static JsonObject? Root(Tunnel t)
    {
        if (t.Type != TunnelType.Snakey) return null;
        try { return JsonNode.Parse(t.Conf) as JsonObject; }
        catch (JsonException) { return null; }
    }

    private static void Put(Tunnel t, JsonObject root) =>
        t.Conf = root.ToJsonString(new JsonSerializerOptions { WriteIndented = true, NewLine = "\n", Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) + "\n";

    /// The protocols the tunnel's settings can use, in Mamba, Viper, Boa order.
    public static List<SnakeyProtocol> SnakeyProtocols(this Tunnel t)
    {
        var root = Root(t);
        return root is null ? [] : Enum.GetValues<SnakeyProtocol>().Where(p => root[p.ConfName()] is JsonObject).ToList();
    }

    /// The one protocol the tunnel is pinned to; null: it tries what the
    /// server offers, Mamba, then Viper, then Boa.
    public static SnakeyProtocol? PinnedSnakeyProtocol(this Tunnel t) =>
        Root(t)?["transports"] is JsonArray { Count: 1 } list && list[0] is JsonValue v && v.TryGetValue<string>(out var s) ? Parse(s) : null;

    /// Pins the tunnel to one protocol, or (null) lets it try them all.
    public static bool SetSnakeyProtocol(this Tunnel t, SnakeyProtocol? p)
    {
        var root = Root(t);
        if (root is null) return false;
        if (p is { } one) root["transports"] = new JsonArray(one.ConfName());
        else root.Remove("transports");
        Put(t, root);
        return true;
    }

    /// This computer's Mamba public key, which the server's owner adds
    /// after the pin. Null when the tunnel has no Mamba settings.
    public static string? SnakeyMambaKey(this Tunnel t) =>
        Root(t)?["mamba"]?["pub"] is JsonValue v && v.TryGetValue<string>(out var s) && s.Length > 0 ? s : null;

    /// Whether the Viper path paces with BBR; null without Viper settings.
    public static bool? SnakeyUsesBbr(this Tunnel t) =>
        Root(t)?["quic"] is JsonObject q ? q["congestion"] is JsonValue v && v.TryGetValue<string>(out var s) && s == "bbr" : null;

    public static bool SetSnakeyBbr(this Tunnel t, bool on)
    {
        var root = Root(t);
        if (root?["quic"] is not JsonObject q) return false;
        if (on) q["congestion"] = "bbr";
        else q.Remove("congestion");
        Put(t, root);
        return true;
    }

    /// The device name and pin in the tunnel's settings.
    public static (string name, string pin)? SnakeyDevice(this Tunnel t)
    {
        var root = Root(t);
        var pin = root?["pin"] is JsonValue p && p.TryGetValue<string>(out var s) ? s : null;
        if (string.IsNullOrEmpty(pin)) return null;
        var name = root!["name"] is JsonValue n && n.TryGetValue<string>(out var m) ? m : "";
        return (name, pin);
    }
}
