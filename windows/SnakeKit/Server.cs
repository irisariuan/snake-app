using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace SnakeKit;

// This computer as a server for other devices, as a router is: a snakey
// server (devices connect to it), gateway mode (devices without an app
// use it as their router), an OpenVPN and a WireGuard server. The helper
// runs them and keeps them in a file of their own (snake-core
// daemon/server.go):
//
//     GET /v1/server   what is set up, without private keys, and how it goes
//     PUT /v1/server   a new setup; keys left out are kept

/// The setup of the server (snake-core config.Server). A save replaces
/// the whole setup: a field left out would be switched off, so fields
/// this app does not know are sent back too (Extra).
public sealed class ServerConfig
{
    public const int DefaultPort = 4443, DefaultMambaPort = 7443, DefaultCobraPort = 7443;
    public const string DefaultAddress = "10.98.0.1/24";
    /// Where the server waits for a device to pair (TCP).
    public const int PairPort = 7445;

    [JsonPropertyName("on")] public bool On { get; set; }
    /// The name or address devices dial.
    [JsonPropertyName("host")] public string Host { get; set => field = value ?? ""; } = "";
    /// The server's certificate (public). Sent back as it came, so the
    /// helper keeps the key that goes with it.
    [JsonPropertyName("cert")] public string Cert { get; set => field = value ?? ""; } = "";
    /// Viper's UDP port, and Boa's TCP port.
    [JsonPropertyName("port")] public int Port { get; set; }
    [JsonPropertyName("no_viper")] public bool NoViper { get; set; }
    /// Boa.
    [JsonPropertyName("ws")] public bool Ws { get; set; }
    /// 0: that protocol is off.
    [JsonPropertyName("mamba_port")] public int MambaPort { get; set; }
    [JsonPropertyName("cobra_port")] public int CobraPort { get; set; }
    /// Krait: devices and this computer find each other through the
    /// meeting point (an https address); no port has to be open.
    [JsonPropertyName("krait")] public bool Krait { get; set; }
    [JsonPropertyName("krait_meet")] public string KraitMeet { get; set => field = value ?? ""; } = "";
    /// Servers that tell this computer its public address (none: the default).
    [JsonPropertyName("krait_stun")] public List<string> KraitStun { get; set => field = value ?? []; } = [];
    [JsonPropertyName("passthrough")] public bool Passthrough { get; set; }
    [JsonPropertyName("congestion")] public string Congestion { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("mtu")] public int Mtu { get; set; }
    /// The server's address in the tunnel network ("": the default).
    [JsonPropertyName("address")] public string Address { get; set => field = value ?? ""; } = "";
    /// What devices send through the server (none: everything).
    [JsonPropertyName("routes")] public List<string> Routes { get; set => field = value ?? []; } = [];
    [JsonPropertyName("devices")] public List<ServerDevice> Devices { get; set => field = value ?? []; } = [];
    [JsonPropertyName("gateway")] public ServerGateway Gateway { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("openvpn")] public ServerOpenVpn OpenVpn { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("wireguard")] public ServerWireGuard WireGuard { get; set => field = value ?? new(); } = new();
    /// The computer may sleep while it serves.
    [JsonPropertyName("allow_sleep")] public bool AllowSleep { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public ServerConfig Copy() => Json.Read<ServerConfig>(Json.Write(this));

    /// Never switched on and no port chosen: the helper then starts it
    /// with its default ports (Viper and Mamba).
    [JsonIgnore] public bool IsNew => Cert.Length == 0 && Port == 0 && MambaPort == 0 && CobraPort == 0 && !Krait && !NoViper;

    /// Something is switched on.
    [JsonIgnore] public bool ServesAny => On || Gateway.On || OpenVpn.On || WireGuard.On;

    /// Every name a device rule (device:NAME) can mean. They are one
    /// set: two devices may not share a name.
    [JsonIgnore]
    public IEnumerable<string> DeviceNames =>
        [.. Devices.Select(d => d.Name), .. Gateway.Devices.Select(d => d.Name), .. OpenVpn.Clients.Select(c => c.Name), .. WireGuard.Clients.Select(c => c.Name)];

    /// The clients of one of the servers for VPN apps.
    public List<VpnClient> ClientsOf(ServerVpn vpn) => vpn == ServerVpn.OpenVpn
        ? [.. OpenVpn.Clients.Select(c => new VpnClient(vpn, c.Cn, c.Name, c.Address))]
        : [.. WireGuard.Clients.Select(c => new VpnClient(vpn, c.PublicKey, c.Name, c.Address))];

    public void Remove(VpnClient client)
    {
        if (client.Vpn == ServerVpn.OpenVpn) OpenVpn.Clients.RemoveAll(c => c.Cn == client.Key);
        else WireGuard.Clients.RemoveAll(c => c.PublicKey == client.Key);
    }

    /// Whether a device has this name already (capitals do not count).
    public bool NameTaken(string name) => DeviceNames.Any(n => string.Equals(n, name.Trim(), StringComparison.OrdinalIgnoreCase));

    /// What to do on the router at home.
    public string PortsNote(string here)
    {
        var ports = Protocols.Select(p => p.PortText).OfType<string>().ToList();
        if (ports.Count == 0) return Tr.F($"Krait needs no port on your router. Devices find {here} through the meeting point, then connect to it directly.");
        var list = string.Join(", ", ports);
        return Krait
            ? Tr.F($"To connect from outside your home, forward these ports to {here} on your router: {list}. Krait works without that.")
            : Tr.F($"To connect from outside your home, forward these ports to {here} on your router: {list}.");
    }

    /// The protocols that are on, with their ports.
    [JsonIgnore]
    public List<ServerProtocol> Protocols
    {
        get
        {
            var port = Port == 0 ? DefaultPort : Port;
            var mamba = IsNew ? DefaultMambaPort : MambaPort;
            var all = new List<ServerProtocol>();
            if (mamba != 0) all.Add(new(SnakeyProtocol.Mamba, mamba));
            if (Krait) all.Add(new(SnakeyProtocol.Krait, null));
            if (CobraPort != 0) all.Add(new(SnakeyProtocol.Cobra, CobraPort));
            if (!NoViper) all.Add(new(SnakeyProtocol.Viper, port));
            if (Ws) all.Add(new(SnakeyProtocol.Boa, port));
            return all;
        }
    }
}

/// A protocol the server offers.
public sealed record ServerProtocol(SnakeyProtocol Kind, int? Port)
{
    /// "UDP 7443", as in a router's port forwarding. Null: no port that
    /// devices must reach (Krait).
    public string? PortText => Port is null ? null : (Kind is SnakeyProtocol.Mamba or SnakeyProtocol.Viper ? "UDP " : "TCP ") + Port;
}

/// A device the snakey server lets in.
public sealed class ServerDevice
{
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    /// The device's key pin, which is what tells it apart.
    [JsonPropertyName("pin")] public string Pin { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("mamba_key")] public string MambaKey { get; set => field = value ?? ""; } = "";
    /// Its address in the tunnel network (given by the helper).
    [JsonPropertyName("address")] public string Address { get; set => field = value ?? ""; } = "";
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// Gateway mode: devices without an app set this computer as their router.
public sealed class ServerGateway
{
    [JsonPropertyName("on")] public bool On { get; set; }
    /// The interface the devices are on ("": the real network's).
    [JsonPropertyName("interface")] public string Interface { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("devices")] public List<GatewayDevice> Devices { get; set => field = value ?? []; } = [];
    /// The network it was switched on at ("home", set by the helper) is in here.
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// A name for a device of gateway mode, by its address.
public sealed class GatewayDevice
{
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("address")] public string Address { get; set => field = value ?? ""; } = "";
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// The servers for devices that have a VPN app but not Snake.
public enum ServerVpn { OpenVpn, WireGuard }

public static class ServerVpns
{
    public static string Shown(this ServerVpn vpn) => vpn == ServerVpn.OpenVpn ? "OpenVPN" : "WireGuard";
    /// As in the helper's paths.
    public static string Path(this ServerVpn vpn) => vpn == ServerVpn.OpenVpn ? "openvpn" : "wireguard";
    /// Of its profiles.
    public static string Extension(this ServerVpn vpn) => vpn == ServerVpn.OpenVpn ? ".ovpn" : ".conf";
}

/// A client of one of those servers, as the Server page lists it. Key is
/// what tells it apart: its certificate's name, or its public key.
public sealed record VpnClient(ServerVpn Vpn, string Key, string Name, string Address = "");

/// The OpenVPN server. Its public certificates are in Extra, sent back
/// as they came.
public sealed class ServerOpenVpn
{
    public const int DefaultPort = 1194;
    public const string DefaultNetwork = "10.99.0.0/24";

    [JsonPropertyName("on")] public bool On { get; set; }
    /// 0: 1194.
    [JsonPropertyName("port")] public int Port { get; set; }
    [JsonPropertyName("tcp")] public bool Tcp { get; set; }
    /// The clients' network ("": the default).
    [JsonPropertyName("network")] public string Network { get; set => field = value ?? ""; } = "";
    /// Changed only by adding and removing a client, never by a save.
    [JsonPropertyName("clients")] public List<OpenVpnClient> Clients { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// "UDP 1194".
    [JsonIgnore] public string PortText => (Tcp ? "TCP " : "UDP ") + (Port == 0 ? DefaultPort : Port);
}

public sealed class OpenVpnClient
{
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    /// Its certificate's name.
    [JsonPropertyName("cn")] public string Cn { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("address")] public string Address { get; set => field = value ?? ""; } = "";
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// The WireGuard server. Its private key never leaves the helper.
public sealed class ServerWireGuard
{
    public const int DefaultPort = 51820;
    public const string DefaultNetwork = "10.97.0.0/24";

    [JsonPropertyName("on")] public bool On { get; set; }
    /// 0: 51820.
    [JsonPropertyName("port")] public int Port { get; set; }
    /// The clients' network ("": the default).
    [JsonPropertyName("network")] public string Network { get; set => field = value ?? ""; } = "";
    /// Changed only by adding and removing a client, never by a save.
    [JsonPropertyName("clients")] public List<WireGuardClient> Clients { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// "UDP 51820".
    [JsonIgnore] public string PortText => "UDP " + (Port == 0 ? DefaultPort : Port);
}

public sealed class WireGuardClient
{
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("public_key")] public string PublicKey { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("address")] public string Address { get; set => field = value ?? ""; } = "";
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// What GET /v1/server answers: the setup and how each part goes.
public sealed class ServerView
{
    /// null: nothing was ever set up.
    [JsonPropertyName("config")] public ServerConfig? Config { get; set; }
    [JsonPropertyName("status")] public ServerStatus Status { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("gateway")] public GatewayStatus Gateway { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("openvpn")] public VpnServerStatus OpenVpn { get; set => field = value ?? new(); } = new();
    /// null: a helper from before there was a WireGuard server.
    [JsonPropertyName("wireguard")] public VpnServerStatus? WireGuard { get; set; }
    [JsonPropertyName("serving")] public ServingStatus Serving { get; set => field = value ?? new(); } = new();
    /// The setup's file is damaged; the helper refuses changes.
    [JsonPropertyName("file_error")] public string? FileError { get; set; }
    /// Which setup Config is: a change of it is saved with this. null: an
    /// older helper, which does not look at it.
    [JsonPropertyName("revision")] public string? Revision { get; set; }

    /// How a part goes, in a few words. on is the switch on screen,
    /// which can be ahead of the helper's word for a moment.
    public static string State(bool on, PartStatus part)
    {
        if (!on) return Tr.T("Off");
        if (!part.On) return Tr.T("Starting…");
        if (!string.IsNullOrEmpty(part.Error)) return Format.Sentence(part.Error);
        return part.Running ? Tr.T("On") : Tr.T("Starting…");
    }

    /// A device's live connection to the snakey server.
    public ServerSession? Session(ServerDevice device) => Status.Sessions.LastOrDefault(s => s.Device == device.Name);
}

/// What the parts have in common.
public abstract class PartStatus
{
    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("running")] public bool Running { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
}

public sealed class ServerStatus : PartStatus
{
    /// The line that sets a device up. It holds the server's knock key:
    /// shown only when asked for.
    [JsonPropertyName("invite")] public string? Invite { get; set; }
    [JsonPropertyName("invite_error")] public string? InviteError { get; set; }
    /// Whether Krait is on. Null: the helper is too old to have it.
    [JsonPropertyName("krait")] public bool? Krait { get; set; }
    /// The server's room at the meeting point, which its owner may have to
    /// allow. Kept private: who knows it can see whether the server is on.
    [JsonPropertyName("krait_room")] public string? KraitRoom { get; set; }
    /// The server is at the meeting point: devices can find it.
    [JsonPropertyName("krait_online")] public bool KraitOnline { get; set; }
    /// How Krait goes, beside its name.
    [JsonIgnore] public string KraitText => KraitOnline ? Tr.T("Ready, no port needed") : Tr.T("Connecting to the meeting point…");
    [JsonPropertyName("sessions")] public List<ServerSession> Sessions { get; set => field = value ?? []; } = [];
}

public sealed class ServerSession
{
    [JsonPropertyName("device")] public string Device { get; set; } = "";
    /// "mamba", "krait", "cobra", "quic" or "ws".
    [JsonPropertyName("transport")] public string Transport { get; set => field = value ?? ""; } = "";

    /// "Connected over Mamba".
    [JsonIgnore] public string Text => Tr.T("Connected over ") + (Snakey.Parse(Transport)?.Shown() ?? Transport);
}

public sealed class GatewayStatus : PartStatus
{
    /// What devices set as their router, and as their DNS server.
    [JsonPropertyName("address")] public string? Address { get; set; }
    [JsonPropertyName("dns")] public string? Dns { get; set; }
}

/// The OpenVPN or the WireGuard server.
public sealed class VpnServerStatus : PartStatus
{
    public sealed class Client
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
    }

    [JsonPropertyName("connected")] public List<Client> Connected { get; set => field = value ?? []; } = [];
}

public sealed class ServingStatus
{
    [JsonPropertyName("awake")] public bool Awake { get; set; }
    [JsonPropertyName("awake_error")] public string? AwakeError { get; set; }
    [JsonPropertyName("firewall_error")] public string? FirewallError { get; set; }
}

/// A new client of the OpenVPN or the WireGuard server: its profile holds
/// the client's private key, which the helper does not keep, so it is
/// handed out once.
public sealed class VpnProfile
{
    /// Not in the helper's answer: what was asked for.
    [JsonIgnore] public ServerVpn Vpn { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("profile")] public string Profile { get; set; } = "";

    /// A file name for it: the client's name without what a file name
    /// cannot hold.
    [JsonIgnore]
    public string FileName
    {
        get
        {
            if (Vpn == ServerVpn.WireGuard) return TunnelName + ".conf";
            var safe = new string(Name.Select(c => char.IsControl(c) || "/\\:*?\"<>|".Contains(c) ? '-' : c).ToArray()).Trim('.', ' ');
            return (safe.Length == 0 ? "client" : safe) + ".ovpn";
        }
    }

    /// The WireGuard apps name the tunnel after the file, and Android's
    /// and wg-quick take only 15 of these characters.
    private string TunnelName
    {
        get
        {
            var safe = new string(Name.EnumerateRunes().Select(r => char.IsAsciiLetterOrDigit((char)r.Value) && r.IsAscii || "_=+.-".Contains(r.ToString()) ? (char)r.Value : '-').ToArray())
                .TrimStart('.', '-');
            safe = safe[..Math.Min(safe.Length, 15)].TrimEnd('.', '-');
            return safe.Length == 0 ? "client" : safe;
        }
    }

    /// Writes the profile to a file only its owner (and this computer's
    /// administrators) can read: it holds a private key. It takes the place
    /// of a file that was there only once it is complete, and does not
    /// take over that file's permissions.
    public void WriteTo(string path)
    {
        var bytes = System.Text.Encoding.UTF8.GetBytes(Profile);
        var draft = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var file = OperatingSystem.IsWindows() ? CreatePrivate(draft) : new FileStream(draft, new FileStreamOptions
            {
                Mode = FileMode.CreateNew, Access = FileAccess.Write, UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite,
            }))
                file.Write(bytes);
            File.Move(draft, path, overwrite: true);
        }
        catch
        {
            try { File.Delete(draft); }
            catch (Exception) { }
            throw;
        }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static FileStream CreatePrivate(string path)
    {
        using var me = System.Security.Principal.WindowsIdentity.GetCurrent();
        var rules = new System.Security.AccessControl.FileSecurity();
        // Nothing from the folder.
        rules.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        foreach (var who in new[]
        {
            me.User!,
            new System.Security.Principal.SecurityIdentifier(System.Security.Principal.WellKnownSidType.BuiltinAdministratorsSid, null),
            new System.Security.Principal.SecurityIdentifier(System.Security.Principal.WellKnownSidType.LocalSystemSid, null),
        })
            rules.AddAccessRule(new(who, System.Security.AccessControl.FileSystemRights.FullControl, System.Security.AccessControl.AccessControlType.Allow));
        return new FileInfo(path).Create(FileMode.CreateNew, System.Security.AccessControl.FileSystemRights.Write, FileShare.None, 4096, FileOptions.None, rules);
    }
}

/// The server waiting for one device to pair by icons
/// (snake-core snakey/wait.go).
public sealed class ServerPairing
{
    /// Waiting: no device yet. Icons: shown to compare, and the person here
    /// has not answered (an older helper: a newer one shows Enter and stays
    /// at waiting). Other: matched here; the device has not answered.
    public const string Waiting = "waiting", IconsShown = "icons", Other = "other", Done = "done", Failed = "failed", Canceled = "canceled";

    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("state")] public string State { get; set; } = "";
    /// The icons to enter on the device; empty with an older helper.
    [JsonPropertyName("enter")] public List<PairJoin.Icon> Enter { get; set => field = value ?? []; } = [];
    /// While waiting: a connected device of an older version, which cannot
    /// take those icons; the person may compare its own instead.
    [JsonPropertyName("older")] public OlderDevice? Older { get; set; }
    /// An older device came that this wait cannot take any more.
    [JsonPropertyName("older_refused")] public bool OlderRefused { get; set; }
    /// An older device came that asks for 7 icons. When it connects again,
    /// its icons can be compared.
    [JsonPropertyName("older_again")] public bool OlderAgain { get; set; }
    /// The icons to compare.
    [JsonPropertyName("icons")] public List<PairJoin.Icon> Icons { get; set => field = value ?? []; } = [];
    /// The name the device was added under.
    [JsonPropertyName("device")] public string? Device { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// Where devices reach this computer, and the QR code's text.
    [JsonPropertyName("addresses")] public List<string> Addresses { get; set => field = value ?? []; } = [];
    [JsonPropertyName("qr")] public string? Qr { get; set; }
    /// Devices on this network can find the server by themselves.
    [JsonPropertyName("nearby")] public bool Nearby { get; set; }

    public sealed class OlderDevice
    {
        [JsonPropertyName("from")] public string From { get; set; } = "";
        [JsonPropertyName("icons")] public List<PairJoin.Icon> Icons { get; set => field = value ?? []; } = [];
    }

    /// A state this app does not know ends the wait too.
    [JsonIgnore] public bool IsOver => State is not (Waiting or IconsShown or Other);
}

public static partial class Snakey
{
    /// How a device code starts: what a device that was set up with an
    /// invite shows for the server's owner. Public keys only.
    public const string DevicePrefix = "snakey-device:";

    private sealed class DeviceCode
    {
        [JsonPropertyName("v")] public int V { get; set; }
        [JsonPropertyName("name")] public string? Name { get; set; }
        [JsonPropertyName("pin")] public string? Pin { get; set; }
        [JsonPropertyName("mamba_key")] public string? MambaKey { get; set; }
    }

    /// The device in a pasted device code (snakey-protocol
    /// cmd/snakey/devicecode.go) or in a pasted pin ("sha256:…"), named
    /// as the code says; null when the text holds neither.
    public static ServerDevice? DeviceIn(string? text)
    {
        var t = (text ?? "").Trim();
        var at = t.IndexOf(DevicePrefix, StringComparison.Ordinal);
        if (at < 0) return IsPin(t) ? new ServerDevice { Pin = t } : null;
        // Line breaks a mail program put in the middle are dropped.
        var body = new string(t[(at + DevicePrefix.Length)..].Where(c => !char.IsWhiteSpace(c)).ToArray());
        try
        {
            var code = JsonSerializer.Deserialize<DeviceCode>(System.Buffers.Text.Base64Url.DecodeFromChars(body));
            return code is { V: 1 } && IsPin(code.Pin) ? new ServerDevice { Name = code.Name ?? "", Pin = code.Pin!, MambaKey = code.MambaKey ?? "" } : null;
        }
        catch (Exception e) when (e is FormatException or JsonException)
        {
            return null;
        }
    }

    /// The code a device hands to the server's owner, read back by
    /// DeviceIn; null when the pin is not one.
    public static string? CodeOf(string? name, string? pin, string? mambaKey)
    {
        if (!IsPin(pin)) return null;
        var code = new JsonObject { ["v"] = 1, ["pin"] = pin };
        if (!string.IsNullOrEmpty(name)) code["name"] = name;
        if (!string.IsNullOrEmpty(mambaKey)) code["mamba_key"] = mambaKey;
        return DevicePrefix + System.Buffers.Text.Base64Url.EncodeToString(System.Text.Encoding.UTF8.GetBytes(code.ToJsonString()));
    }

    /// "sha256:" and 32 bytes as base64 without padding.
    private static bool IsPin(string? text) =>
        text is not null && text.StartsWith("sha256:", StringComparison.Ordinal) && text.Length == 7 + 43
        && Convert.TryFromBase64String(text[7..] + "=", new byte[32], out var n) && n == 32;
}
