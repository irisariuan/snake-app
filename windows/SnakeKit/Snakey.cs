using System.Text.Json;
using System.Text.Json.Nodes;

namespace SnakeKit;

/// The snake family of snakey protocols, by their config names: Mamba
/// ("mamba"), Krait ("krait"), Cobra ("cobra"), Viper ("quic") and Boa ("ws").
public enum SnakeyProtocol { Mamba, Krait, Cobra, Viper, Boa }

public static partial class Snakey
{
    public const string InvitePrefix = "snakey-invite:";

    /// The name in the tunnel's settings ("transports" and the block key).
    public static string ConfName(this SnakeyProtocol p) => p switch { SnakeyProtocol.Mamba => "mamba", SnakeyProtocol.Krait => "krait", SnakeyProtocol.Cobra => "cobra", SnakeyProtocol.Viper => "quic", _ => "ws" };

    public static string Shown(this SnakeyProtocol p) => p.ToString();

    public static string Summary(this SnakeyProtocol p) => p switch
    {
        SnakeyProtocol.Mamba => Tr.T("plain UDP, smallest overhead"),
        SnakeyProtocol.Krait => Tr.T("a direct path to a server with no open port, as WebRTC finds it"),
        SnakeyProtocol.Cobra => Tr.T("several TCP connections, for networks that block UDP"),
        SnakeyProtocol.Viper => Tr.T("HTTP/3 over UDP"),
        _ => Tr.T("WebSocket over TLS, works through a CDN"),
    };

    /// Reads a config name or a snake name ("viper" is quic, "boa" is ws).
    public static SnakeyProtocol? Parse(string name) => name.ToLowerInvariant() switch
    {
        "mamba" => SnakeyProtocol.Mamba,
        "krait" => SnakeyProtocol.Krait,
        "cobra" => SnakeyProtocol.Cobra,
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

    /// The protocols the tunnel's settings can use, in Mamba, Krait, Cobra, Viper, Boa order.
    public static List<SnakeyProtocol> SnakeyProtocols(this Tunnel t)
    {
        var root = Root(t);
        return root is null ? [] : Enum.GetValues<SnakeyProtocol>().Where(p => root[p.ConfName()] is JsonObject).ToList();
    }

    /// The one protocol the tunnel is pinned to; null: it tries what the
    /// server offers, one after another.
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

    /// The protocols that use the Mamba key, and that know passthrough.
    private static readonly string[] WithMambaKey = ["mamba", "krait", "cobra"];

    /// This computer's Mamba public key, which the server's owner adds
    /// after the pin. Krait and Cobra use the same key and keep a copy only
    /// without Mamba. Null when the tunnel has none of them.
    public static string? SnakeyMambaKey(this Tunnel t)
    {
        var root = Root(t);
        foreach (var name in WithMambaKey)
            if (root?[name]?["pub"] is JsonValue v && v.TryGetValue<string>(out var s) && s.Length > 0) return s;
        return null;
    }

    /// Whether Mamba, Krait and Cobra encrypt only the headers of packets that
    /// already carry TLS or QUIC ("passthrough"); null without any of them.
    public static bool? SnakeyPassthrough(this Tunnel t)
    {
        var root = Root(t);
        if (root is null || !WithMambaKey.Any(n => root[n] is JsonObject)) return null;
        return root["passthrough"] is JsonValue v && v.TryGetValue<bool>(out var on) && on;
    }

    public static bool SetSnakeyPassthrough(this Tunnel t, bool on)
    {
        var root = Root(t);
        if (root is null || !WithMambaKey.Any(n => root[n] is JsonObject)) return false;
        if (on) root["passthrough"] = true;
        else root.Remove("passthrough");
        Put(t, root);
        return true;
    }

    /// What the passthrough switch does, as people read it.
    public static string PassthroughNote => Tr.T("Passthrough: off by default. Mamba, Krait and Cobra then encrypt only the headers of traffic that is already encrypted (HTTPS, HTTP/3), which saves CPU. The tunnel no longer hides or checks those payloads: someone on the path sees the inner encrypted records and could change them without the tunnel noticing. It changes only what this computer sends.");

    /// Under the fast hop switch in the tunnel's editor.
    public static string FastHopNote => Tr.T("Fast Hop: off by default. When the server passes your traffic on to further Snakey servers, Snake connects straight to the furthest one that allows it and skips the servers between. That server then sees this device's own address, so use it only with servers you trust. Passes must be on for the next one at every server on the way.");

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

    /// The pin of the server the tunnel ends at; null: it names none.
    public static string? SnakeyServerPin(this Tunnel t) =>
        Root(t)?["server_pin"] is JsonValue v && v.TryGetValue<string>(out var s) && s.Length > 0 ? s : null;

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
