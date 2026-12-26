using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

// The helper's JSON, as the Go core writes it (snake-core: config,
// daemon and engine packages). Go writes an empty list as null, so every
// list here turns null into an empty list. Fields this app does not
// know are kept and written back (Extra).

public static class Mode
{
    public const string Isolated = "isolated";
    public const string Connected = "connected";
}

public static class TunnelType
{
    public const string WireGuard = "wireguard";
    public const string OpenVPN = "openvpn";
    public const string Snakey = "snakey";

    /// How a type is written for people.
    public static string Label(string type) => type switch
    {
        WireGuard => "WireGuard",
        OpenVPN => "OpenVPN",
        Snakey => "Snakey",
        _ => type,
    };

    /// How a tunnel is shown and mentioned everywhere: "Name (Type)".
    public static string Label(string name, string type) => $"{name} ({Label(type)})";

    /// The same for a tunnel of a router, whose id tells its type: wgc and
    /// ovpnc are the firmware's VPN clients; wgx, ovx and skx are run by Snake.
    public static string RouterLabel(string id, string? name)
    {
        var shown = string.IsNullOrEmpty(name) ? id : name;
        return id.TrimEnd('0', '1', '2', '3', '4', '5', '6', '7', '8', '9') switch
        {
            "wgc" or "wgx" => Label(shown, WireGuard),
            "ovpnc" or "ovx" => Label(shown, OpenVPN),
            "skx" => Label(shown, Snakey),
            _ => shown,
        };
    }
}

/// What a policy does with its connections. Via hands them to a saved
/// router, which routes them by its own rules.
public enum PolicyKind { Tunnel, Via, Direct, Block }

/// The words of the configuration file for actions and settings.
public static class Words
{
    public const string Tunnel = "tunnel", Via = "via", Direct = "direct", Block = "block";
    /// At a saved router only: its policy carries the connections, or the router decides by itself.
    public const string RouterPolicy = "router_policy", RouterDecides = "router_decides";
    public const string FallbackTunnels = "tunnels", FallbackBlock = "block";
    public const string Ipv6Tunnel = "tunnel", Ipv6Block = "block";
    public const string DnsAnnounced = "announced";
    /// Device-wide encrypted DNS: each policy decides, always refused, never refused.
    public const string ByPolicy = "policy", Always = "always", Never = "never";
}

/// What a policy does at one place (on a saved router's network).
public sealed class Place
{
    [JsonPropertyName("action")] public string? Action { get; set; }
    [JsonPropertyName("via")] public string? Via { get; set; }
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    /// The tunnel picked in that policy, by its id at the router.
    [JsonPropertyName("router_tunnel")] public string? RouterTunnel { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsEmpty => string.IsNullOrEmpty(Action);
}

/// Leak protection. Every field may be unset: then the folder's value
/// counts, then the global one, then "off".
public sealed class Leak
{
    [JsonPropertyName("dns_server")] public string? DnsServer { get; set; }
    [JsonPropertyName("block_dot")] public bool? BlockDot { get; set; }
    [JsonPropertyName("block_doh")] public bool? BlockDoh { get; set; }
    /// BlockDot / BlockDoh was chosen for this policy or folder, so it wins
    /// over the device-wide mode too. Without it "block for all" and
    /// "allow for all" win over the value.
    [JsonPropertyName("own_dot")] public bool? OwnDot { get; set; }
    [JsonPropertyName("own_doh")] public bool? OwnDoh { get; set; }
    /// Whether browsers are asked to turn their own encrypted DNS off, for
    /// this policy's lookups. null: as the level above.
    [JsonPropertyName("doh_canary")] public bool? DohCanary { get; set; }
    [JsonPropertyName("block_quic")] public bool? BlockQuic { get; set; }
    [JsonPropertyName("ipv6")] public string? Ipv6 { get; set; }
    /// How DnsServer is asked: DnsChoice.Tls, DnsChoice.Https or null (not
    /// encrypted), the name on its certificate and the path of DNS over
    /// HTTPS (null: the usual ones). Set beside DnsServer only.
    [JsonPropertyName("dns_protocol")] public string? DnsProtocol { get; set; }
    [JsonPropertyName("dns_tls_name")] public string? DnsTlsName { get; set; }
    [JsonPropertyName("dns_doh_path")] public string? DnsDohPath { get; set; }
    /// Calls (WebRTC) a program begins while it uses the policy's sites go
    /// the policy's way too.
    [JsonPropertyName("webrtc")] public bool? WebRtc { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore]
    public bool IsEmpty => string.IsNullOrEmpty(DnsServer) && BlockDot is null && BlockDoh is null && OwnDot is null && OwnDoh is null && DohCanary is null && BlockQuic is null && WebRtc is null && string.IsNullOrEmpty(Ipv6) && Extra is null;

    /// This on top of a base: the fields set here win.
    public Leak Over(Leak? b) => new()
    {
        DnsServer = string.IsNullOrEmpty(DnsServer) ? b?.DnsServer : DnsServer,
        DnsProtocol = string.IsNullOrEmpty(DnsServer) ? b?.DnsProtocol : DnsProtocol,
        DnsTlsName = string.IsNullOrEmpty(DnsServer) ? b?.DnsTlsName : DnsTlsName,
        DnsDohPath = string.IsNullOrEmpty(DnsServer) ? b?.DnsDohPath : DnsDohPath,
        BlockDot = BlockDot ?? b?.BlockDot,
        BlockDoh = BlockDoh ?? b?.BlockDoh,
        OwnDot = BlockDot is null ? b?.OwnDot : OwnDot,
        OwnDoh = BlockDoh is null ? b?.OwnDoh : OwnDoh,
        DohCanary = DohCanary ?? b?.DohCanary,
        BlockQuic = BlockQuic ?? b?.BlockQuic,
        WebRtc = WebRtc ?? b?.WebRtc,
        Ipv6 = string.IsNullOrEmpty(Ipv6) ? b?.Ipv6 : Ipv6,
    };
}

/// What the global settings and a folder give the policies under them.
public class Settings
{
    [JsonPropertyName("tunnels")] public List<string>? Tunnels { get; set; }
    [JsonPropertyName("kill_switch")] public bool? KillSwitch { get; set; }
    [JsonPropertyName("leak")] public Leak? Leak { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// Drops parts that say nothing, so the file stays small.
    public void Tidy()
    {
        if (Tunnels is { Count: 0 }) Tunnels = null;
        if (Leak is { IsEmpty: true }) Leak = null;
    }

    [JsonIgnore] public bool SaysNothing => Tunnels is null or { Count: 0 } && KillSwitch is null && Leak is null or { IsEmpty: true } && Extra is null;
}

/// A folder of the policy list: a name, an off switch for all of its
/// policies, and settings for them.
public sealed class Folder : Settings
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("off")] public bool? Off { get; set; }
    /// The folder this one is in (null: the top level). Settings come from
    /// the innermost folder out; a folder that is off turns off all in it.
    [JsonPropertyName("parent")] public string? Parent { get; set; }
    /// For a folder with no policies in it (at any depth): how many
    /// policies come before it in the list, which places it.
    [JsonPropertyName("at")] public int? At { get; set; }
    /// The folder of the policies that follow a router: it holds those and
    /// nothing else (Follow.cs).
    [JsonPropertyName("from")] public Origin? From { get; set; }
}

public sealed class Tunnel
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("type")] public string Type { get; set; } = TunnelType.WireGuard;
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;
    [JsonPropertyName("conf")] public string Conf { get; set; } = "";
    [JsonPropertyName("username")] public string? Username { get; set; }
    [JsonPropertyName("password")] public string? Password { get; set; }
    /// Connects straight to the furthest snakey server behind this one that
    /// allows it (null: off).
    [JsonPropertyName("fast_hop")] public bool? FastHop { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsOpenVPN => Type == TunnelType.OpenVPN;

    /// "Name (Type)": how the tunnel is shown and mentioned.
    [JsonIgnore] public string Label => TunnelType.Label(Name, Type);

    /// True when an OpenVPN profile asks for a user name and password
    /// without naming a file (a bare "auth-user-pass" line).
    [JsonIgnore]
    public bool AsksForSignIn
    {
        get
        {
            if (!IsOpenVPN) return false;
            foreach (var line in Conf.Split('\n'))
            {
                var words = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
                if (words.Length == 1 && words[0] == "auth-user-pass") return true;
            }
            return false;
        }
    }

    [JsonIgnore]
    public bool MissesSignIn => AsksForSignIn && (string.IsNullOrEmpty(Username) || string.IsNullOrEmpty(Password));
}

public sealed class Policy
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;
    /// What it does away from saved routers.
    [JsonPropertyName("action")] public string? Action { get; set; }
    /// The saved router's key when the action is "via".
    [JsonPropertyName("via")] public string? Via { get; set; }
    /// What "via" does while the router cannot be reached: own tunnels (unset too) or block.
    [JsonPropertyName("via_fallback")] public string? ViaFallback { get; set; }
    /// What it does on a saved router's network, by the router's key.
    [JsonPropertyName("at_routers")] public Dictionary<string, Place>? AtRouters { get; set; }
    /// What it does at saved routers that have no entry of their own.
    [JsonPropertyName("other_routers")] public Place? OtherRouters { get; set; }
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    /// Unset: as the folder says, else the global settings.
    [JsonPropertyName("kill_switch")] public bool? KillSwitch { get; set; }
    /// The older single choice; the helper moves it into AtRouters.
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    [JsonPropertyName("leak")] public Leak? Leak { get; set; }
    /// Takes every destination of its programs (of every program when it names none) but the networks the computer is on. The policy's own rules are not used meanwhile.
    [JsonPropertyName("all_traffic")] public bool? AllTraffic { get; set; }
    /// With AllTraffic, its rules are used all the same, but only to block
    /// sites or leave them out (a router's).
    [JsonPropertyName("all_traffic_rules")] public bool? AllTrafficRules { get; set; }
    /// The router it follows (null: this computer's own policy).
    [JsonPropertyName("from")] public Origin? From { get; set; }
    /// The exit it goes to (Exits.cs), where the running profile names no
    /// other. Null: it goes by its own settings above.
    [JsonPropertyName("exit")] public string? Exit { get; set; }
    [JsonPropertyName("folder")] public string? Folder { get; set; }
    [JsonPropertyName("apps")] public List<string> Apps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("exclude_apps")] public List<string> ExcludeApps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    /// Up to 32 bits without a sign (RFC 6793), so more than an int holds.
    [JsonPropertyName("asns")] public List<long> Asns { get; set => field = value ?? []; } = [];
    [JsonPropertyName("cidrs")] public List<string> Cidrs { get; set => field = value ?? []; } = [];
    [JsonPropertyName("lists")] public List<string> Lists { get; set => field = value ?? []; } = [];
    /// What blocked connections see: null or "reject" (refused at once) or
    /// "pretend" (opened, never answered).
    [JsonPropertyName("drop_mode")] public string? DropMode { get; set; }
    /// How it chooses among its tunnels: null in their order, "latency" the
    /// one that answers fastest, "speed" the one with the fastest downloads,
    /// "balanced" by both.
    [JsonPropertyName("selection")] public string? Selection { get; set; }
    /// The country its tunnels must come out in, a code of two letters; null: any.
    [JsonPropertyName("expected_country")] public string? Country { get; set; }
    /// The rules of its MITM tab: what Snake opens of the connections it
    /// takes while HTTPS interception is on. Sent also when it is empty:
    /// without the field the helper keeps the rules.
    [JsonPropertyName("mitm")] public List<string> Mitm { get; set => field = value ?? []; } = [];
    /// Its content rules, which that tab has too. Sent also when there are
    /// none, for the same reason.
    [JsonPropertyName("content")] public List<ContentRule> Content { get; set => field = value ?? []; } = [];
    /// The MITM rule lists it uses, by name: their rules count like the
    /// ones above. Sent also when there are none.
    [JsonPropertyName("mitm_lists")] public List<string> MitmLists { get; set => field = value ?? []; } = [];
    /// Snake also opens the sites of its other rules that need interception
    /// (NeededSite). Sent also when it is off.
    [JsonPropertyName("mitm_auto")] public bool MitmAuto { get; set; }
    /// All of these came from elsewhere: not used until the person says so.
    [JsonPropertyName("mitm_held")] public bool? MitmHeld { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// Blocked connections stay silent.
    [JsonIgnore]
    public bool Pretends
    {
        get => DropMode == "pretend";
        set { if (value != Pretends) DropMode = value ? "pretend" : null; }
    }

    /// Selection as a choice: "" for the order of the tunnels.
    [JsonIgnore]
    public string UseFirst
    {
        get => Selection is null or "priority" ? "" : Selection;
        set { if (value != UseFirst) Selection = value.Length == 0 ? null : value; }
    }

    /// What the policy does; no action in the file means "tunnel".
    [JsonIgnore]
    public PolicyKind Kind
    {
        get => Action switch { Words.Direct => PolicyKind.Direct, Words.Block => PolicyKind.Block, Words.Via => PolicyKind.Via, _ => PolicyKind.Tunnel };
        set => Action = value switch { PolicyKind.Direct => Words.Direct, PolicyKind.Block => Words.Block, PolicyKind.Via => Words.Via, _ => null };
    }

    /// Drops parts that say nothing, so the file stays small.
    public void Tidy()
    {
        if (Kind != PolicyKind.Via)
        {
            Via = null;
            // It counts at a saved router that hands to another one too.
            if (OtherRouters?.Action != Words.Via && AtRouters?.Values.Any(p => p.Action == Words.Via) != true) ViaFallback = null;
        }
        if (AtRouters is not null)
        {
            foreach (var k in AtRouters.Where(e => e.Value.IsEmpty).Select(e => e.Key).ToList()) AtRouters.Remove(k);
            if (AtRouters.Count == 0) AtRouters = null;
        }
        if (OtherRouters is { IsEmpty: true }) OtherRouters = null;
        if (Leak is { IsEmpty: true }) Leak = null;
        if (AllTraffic == false) AllTraffic = null;
        if (string.IsNullOrWhiteSpace(Folder)) Folder = null;
        if (string.IsNullOrEmpty(Exit)) Exit = null;
    }
}

public sealed class RuleList
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("description")] public string? Description { get; set; }
    [JsonPropertyName("source")] public string? Source { get; set; }
    /// The router whose list it is (null: this computer's own).
    [JsonPropertyName("from")] public Origin? From { get; set; }
    [JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    /// Up to 32 bits without a sign (RFC 6793), so more than an int holds.
    [JsonPropertyName("asns")] public List<long> Asns { get; set => field = value ?? []; } = [];
    [JsonPropertyName("cidrs")] public List<string> Cidrs { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// A saved router: its public key, saved when the person chose it.
/// Nothing secret is kept.
public sealed class RouterLink
{
    [JsonPropertyName("key")] public string Key { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("port")] public int? Port { get; set; }
    /// A label such as Home or Office; it changes no routing.
    [JsonPropertyName("group")] public string? Group { get; set; }
    /// More labels, to find it with the search field.
    [JsonPropertyName("tags")] public List<string> Tags { get; set => field = value ?? []; } = [];
    /// This device's tunnel that ends at the router, for policies that go via the router from elsewhere.
    [JsonPropertyName("tunnel")] public string? Tunnel { get; set; }
    /// The names of the policies the router offered when it was last seen.
    [JsonPropertyName("offered")] public List<string>? Offered { get; set; }

    [JsonIgnore] public string Shown => !string.IsNullOrEmpty(Name) ? Name! : !string.IsNullOrEmpty(Group) ? Group! : Tr.T("Router ") + (Key.Length > 8 ? Key[..8] : Key);

    /// Whether the search field's text finds it: in its name, its group or a
    /// tag, in small or large letters, with or without accents. Nothing
    /// typed finds all.
    public bool Matches(string search)
    {
        var q = search.Trim();
        return q.Length == 0 || Tags.Prepend(Group ?? "").Prepend(Shown).Any(t =>
            CultureInfo.InvariantCulture.CompareInfo.IndexOf(t, q, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0);
    }

    /// "work, lab" as tags, each once.
    public static List<string> TagsOf(string text) =>
        text.Split([',', '\uFF0C', '\u3001'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Distinct().ToList();
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public sealed class ClientConfig
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("mode")] public string Mode { get; set; } = SnakeKit.Mode.Isolated;
    [JsonPropertyName("tunnels")] public List<Tunnel> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("policies")] public List<Policy> Policies { get; set => field = value ?? []; } = [];
    [JsonPropertyName("rule_lists")] public List<RuleList> RuleLists { get; set => field = value ?? []; } = [];
    /// The same for the MITM tab. Always sent, also empty: the helper keeps
    /// them when an app leaves them out.
    [JsonPropertyName("mitm_lists")] public List<MitmList> MitmLists { get; set => field = value ?? []; } = [];
    /// Always sent, also empty: the helper keeps them when an app leaves them out.
    [JsonPropertyName("extensions")] public List<ExtensionCode> Extensions { get; set => field = value ?? []; } = [];
    /// Whether the device looks for its saved routers on each network, as
    /// the helper decides it (snake-core WatchesRouters): in connected
    /// mode, and alone as soon as a router is saved (its policies can be
    /// chosen only after they were seen), a policy goes through a router
    /// or a profile is linked to one.
    [JsonIgnore] public bool WatchesRouters =>
        Mode == SnakeKit.Mode.Connected || Routers.Count > 0 || Policies.Any(p => p.Kind == PolicyKind.Via) || Profiles.Any(p => p.Routers is { Count: > 0 });
    [JsonPropertyName("routers")] public List<RouterLink> Routers { get; set => field = value ?? []; } = [];
    /// The one saved router of older versions; the helper moves it into Routers.
    [JsonPropertyName("router")] public RouterLink? Router { get; set; }
    /// Device-wide encrypted DNS (Words.ByPolicy, Always, Never); unset: each policy decides.
    [JsonPropertyName("block_dot")] public string? BlockDot { get; set; }
    [JsonPropertyName("block_doh")] public string? BlockDoh { get; set; }
    /// Tells browsers to turn their own encrypted DNS off; unset: on.
    [JsonPropertyName("doh_canary")] public bool? DohCanary { get; set; }
    /// The lists the two settings above go by; null: the built-in ones.
    [JsonPropertyName("dns_lists")] public DnsLists? DnsLists { get; set; }
    /// Recognise sites by the server name a secure connection begins with;
    /// unset: off.
    [JsonPropertyName("sniff_sni")] public bool? SniffSni { get; set; }
    /// HTTPS interception (null: never set).
    [JsonPropertyName("mitm")] public Interception? Mitm { get; set; }
    /// The tunnel (id) that asks the name lookups no policy takes, away
    /// from saved routers; direct when it can't answer. Null: direct.
    [JsonPropertyName("other_dns")] public string? OtherDns { get; set; }
    [JsonPropertyName("global")] public Settings? Global { get; set; }
    [JsonPropertyName("folders")] public List<Folder> Folders { get; set => field = value ?? []; } = [];
    /// Named ways out that policies share (Exits.cs).
    [JsonPropertyName("exits")] public List<Exit> Exits { get; set => field = value ?? []; } = [];
    /// Every policy has an exit. The helper makes them of the older settings
    /// when this is saved the first time.
    [JsonPropertyName("use_exits")] public bool? UseExits { get; set; }
    /// Only on the way to the helper (Sent).
    [JsonPropertyName("exits_known")] public bool? ExitsKnown { get; set; }
    /// Named sets of the policies above. None: every policy runs.
    [JsonPropertyName("profiles")] public List<Profile> Profiles { get; set => field = value ?? []; } = [];
    /// The profile (id) that runs away from the routers linked to a profile.
    [JsonPropertyName("default_profile")] public int? DefaultProfile { get; set; }
    /// The profile (id) picked by hand: it runs everywhere. Null: automatic.
    [JsonPropertyName("profile_pick")] public int? ProfilePick { get; set; }
    /// True: a policy's on/off belongs to each profile (Profile.Policies
    /// is the set that is on in it). Unset: an older app's configuration,
    /// see Editing.AdoptProfileSwitches.
    [JsonPropertyName("profile_switches")] public bool? ProfileSwitches { get; set; }
    /// Which of the helper's settings these are, or were made from (null:
    /// it does not say). Not part of the settings themselves.
    [JsonPropertyName("revision")] public string? Revision { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// A copy that shares nothing with this one, for editing.
    public ClientConfig Copy() => Json.Read<ClientConfig>(Json.Write(this));

    /// These as they are sent. Whoever sends exits it knows says so, or the
    /// helper takes it for an older program and goes by the older settings.
    public ClientConfig Sent()
    {
        var c = Copy();
        c.ExitsKnown = UseExits == true ? true : null;
        return c;
    }
}

/// A named set of the shared policies, switched to by itself on the
/// saved routers linked to it (a router links to one profile at most).
public sealed class Profile
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("routers")] public List<string>? Routers { get; set; }
    [JsonPropertyName("policies")] public List<int> Policies { get; set => field = value ?? []; } = [];
    /// The exits of policies (by their ids) that have another in this profile.
    [JsonPropertyName("exits")] public Dictionary<int, string>? Exits { get; set; }
    /// The router whose policies it has (null: the person's own profile).
    [JsonPropertyName("from")] public Origin? From { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// The profile running now and why: Picked (by hand), Router (linked to
/// this network's router) or Default.
public sealed class ProfileStatus
{
    public const string Picked = "picked", Router = "router", Default = "default";
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("why")] public string Why { get; set; } = "";
}

/// A pause of routing: everything goes out directly, kill switches too.
/// Until is null for a pause that lasts until resumed.
public sealed class PauseStatus
{
    [JsonPropertyName("until")] public DateTimeOffset? Until { get; set; }

    /// "Paused until 14:05" or "Paused until resumed", in local time.
    public string Text(DateTimeOffset now) => Until is { } u
        ? Tr.F($"Paused until {Clock(u.ToLocalTime(), now.ToLocalTime())}")
        : Tr.T("Paused until resumed");

    // As this computer writes times: "2:05 PM" or "14:05".
    private static string Clock(DateTimeOffset u, DateTimeOffset now)
    {
        var here = System.Globalization.CultureInfo.CurrentCulture;
        var time = u.ToString("t", here);
        return u.Date == now.Date ? time : u.ToString("ddd", here) + " " + time;
    }
}

public sealed class RouterPolicy
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("tag")] public int Tag { get; set; }
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("restricted")] public bool? Restricted { get; set; }
    /// The tunnels a device may pick for its own connections (none from an older router).
    [JsonPropertyName("choices")] public List<RouterChoice> Choices { get; set => field = value ?? []; } = [];
}

/// A tunnel of a router's policy that a device may pick.
public sealed class RouterChoice
{
    [JsonPropertyName("tunnel")] public string Tunnel { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }

    /// The tunnel that carries this pick now: another one while the picked one cannot be used.
    [JsonPropertyName("active")] public string? Active { get; set; }

    [JsonIgnore] public string Label => TunnelType.RouterLabel(Tunnel, Name);
    [JsonIgnore] public bool Usable => Active == Tunnel;
}

public sealed class HomeStatus
{
    public const string Off = "off", Away = "away", Found = "found", Home = "home";

    [JsonPropertyName("state")] public string State { get; set; } = Off;
    [JsonPropertyName("router")] public string? Router { get; set; }
    [JsonPropertyName("key")] public string? Key { get; set; }
    /// The saved router's name and group, at a saved router.
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("group")] public string? Group { get; set; }
    [JsonPropertyName("fingerprint")] public string? Fingerprint { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }
    [JsonPropertyName("policies")] public List<RouterPolicy> Policies { get; set => field = value ?? []; } = [];
    [JsonPropertyName("marking")] public string? Marking { get; set; }
    [JsonPropertyName("missing")] public List<string> Missing { get; set => field = value ?? []; } = [];
    [JsonPropertyName("error")] public string? Error { get; set; }
}

public sealed class TunnelStatus
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("type")] public string Type { get; set; } = "";
    [JsonIgnore] public string Label => TunnelType.Label(Name, Type);
    [JsonPropertyName("running")] public bool Running { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
    [JsonPropertyName("last_handshake")] public DateTimeOffset? LastHandshake { get; set; }
    [JsonPropertyName("rx")] public ulong Rx { get; set; }
    [JsonPropertyName("tx")] public ulong Tx { get; set; }
    /// The snake a connected snakey tunnel uses: Mamba, Viper or Boa.
    [JsonPropertyName("protocol")] public string? Protocol { get; set; }
    /// What the last checks found; null before the first, and from an older helper.
    [JsonPropertyName("health")] public TunnelHealth? Health { get; set; }
    /// What to show of it: nothing while the tunnel does not run.
    [JsonIgnore] public string? HealthText => Running && !IsRestarting && Health?.Text is { Length: > 0 } text ? text : null;

    /// The helper's error while a restart reconnects: not a failure.
    public const string RestartingError = "restarting";
    [JsonIgnore] public bool IsRestarting => Error == RestartingError;
    /// Running and not failing (restarting counts as connecting).
    [JsonIgnore] public bool Healthy => Running && (string.IsNullOrEmpty(Error) || IsRestarting);

    /// ShortState is "Connected over Mamba".
    [JsonIgnore] public bool SaysProtocol => string.IsNullOrEmpty(Error) && Running && !string.IsNullOrEmpty(Protocol);

    [JsonIgnore]
    public string ShortState =>
        IsRestarting ? Tr.T("Restarting") : !string.IsNullOrEmpty(Error) ? Tr.Said(Error) : !Running ? Tr.T("Off")
        : !string.IsNullOrEmpty(Protocol) ? Tr.F($"Connected over {Protocol}")
        : LastHandshake is null ? Tr.T("Waiting for the server") : Tr.T("Connected");
}

public sealed class Totals
{
    [JsonPropertyName("Direct")] public ulong Direct { get; set; }
    [JsonPropertyName("Tunnel")] public ulong Tunnel { get; set; }
    [JsonPropertyName("Blocked")] public ulong Blocked { get; set; }
    [JsonPropertyName("Failed")] public ulong Failed { get; set; }
    [JsonPropertyName("DNS")] public ulong Dns { get; set; }
}

public sealed class HelperStatus
{
    [JsonPropertyName("version")] public string Version { get; set; } = "";
    [JsonPropertyName("build")] public string? Build { get; set; }
    [JsonPropertyName("mode")] public string Mode { get; set; } = SnakeKit.Mode.Isolated;
    [JsonPropertyName("interface")] public string Interface { get; set; } = "";
    [JsonPropertyName("tunnels")] public List<TunnelStatus> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("openvpn")] public bool? OpenVPN { get; set; }
    /// Snakey tunnels work on this system.
    [JsonPropertyName("snakey")] public bool? Snakey { get; set; }
    /// Routing was stopped from the app: no adapter, no routes, no tunnels.
    [JsonPropertyName("stopped")] public bool? Stopped { get; set; }
    [JsonPropertyName("home")] public HomeStatus? Home { get; set; }
    /// The names of the policies each saved router offers, by its key, as
    /// last seen; one not seen yet is absent (null: none was, or an older
    /// helper).
    [JsonPropertyName("router_policies")] public Dictionary<string, List<string>>? RouterPolicies { get; set; }
    /// The profile running now; null: every policy runs.
    [JsonPropertyName("profile")] public ProfileStatus? Profile { get; set; }
    /// Routing is paused (null: not paused).
    [JsonPropertyName("paused")] public PauseStatus? Paused { get; set; }
    [JsonPropertyName("stats")] public Totals Stats { get; set => field = value ?? new(); } = new();
    /// How each policy's connections go right now (null: an older helper).
    [JsonPropertyName("policies")] public List<PolicyWay>? Policies { get; set; }
    [JsonPropertyName("unsupported")] public List<string> Unsupported { get; set => field = value ?? []; } = [];
    /// The revision of the settings the helper has now (null: it routes
    /// nothing, or is an older one).
    [JsonPropertyName("config_revision")] public string? ConfigRevision { get; set; }
    /// In the answer to a save: the revision that save made.
    [JsonPropertyName("revision")] public string? Revision { get; set; }
    /// The settings it knows that older ones drop without a word.
    [JsonPropertyName("features")] public List<string> Features { get; set => field = value ?? []; } = [];
    /// The routers it follows, or asked to (Follow.cs).
    [JsonPropertyName("follows")] public List<FollowStatus> Follows { get; set => field = value ?? []; } = [];
    /// It is a router: others only watch it and switch its policies.
    [JsonPropertyName("router")] public bool Router { get; set; }

    /// The extensions of the settings (without their code).
    [JsonPropertyName("extensions")] public List<ExtensionInfo> Extensions { get; set => field = value ?? []; } = [];
    /// One of them failed several times in a row and rests.
    [JsonIgnore] public bool ExtensionPaused => Extensions.Any(x => x.Paused is not null);

    /// The names of the policies a saved router offers: live on its
    /// network, else as last seen. null: never seen, so not known.
    public List<string>? Offered(string key, RouterLink? saved) =>
        Home?.Key == key ? Home.Policies.Select(p => p.Name).ToList() : RouterPolicies?.GetValueOrDefault(key) ?? saved?.Offered;

    /// Whether it keeps and applies a setting (snake-core daemon.features).
    public bool Knows(string feature) => Features.Contains(feature);

    [JsonIgnore]
    public string ModeText => Home?.State switch
    {
        HomeStatus.Home => Tr.T("At ") + (string.IsNullOrEmpty(Home.Name) ? Tr.T("a saved router") : Home.Name),
        HomeStatus.Found => Tr.T("A Snake router is here, not saved yet"),
        HomeStatus.Away => Tr.T("Away from saved routers"),
        _ => Tr.T("Not looking for routers"),
    };

    /// True where a saved router carries the traffic: on its network, in
    /// connected mode. Alone, the device's own tunnels work there too.
    [JsonIgnore]
    public bool RouterCarries => Mode == SnakeKit.Mode.Connected && Home?.State == HomeStatus.Home;

    /// True when a tunnel the policies use is not working (and no
    /// router carries the traffic in its place).
    [JsonIgnore]
    public bool Trouble => !RouterCarries && Tunnels.Any(t => !t.Healthy);
}

/// The program behind a connection.
public sealed class AppInfo
{
    [JsonPropertyName("pid")] public int? Pid { get; set; }
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("id")] public string? Id { get; set; }
    [JsonPropertyName("parents")] public List<string> Parents { get; set => field = value ?? []; } = [];
    [JsonPropertyName("parent_pids")] public List<int> ParentPids { get; set => field = value ?? []; } = [];
    [JsonPropertyName("owners")] public List<string> Owners { get; set => field = value ?? []; } = [];

    /// "chrome.exe" for C:\Program Files\Google\Chrome\Application\chrome.exe.
    public static string NameOf(string path)
    {
        var i = path.LastIndexOfAny(['\\', '/']);
        return i >= 0 ? path[(i + 1)..] : path;
    }

    [JsonIgnore] public string DisplayName => string.IsNullOrEmpty(Path) ? Id ?? "" : NameOf(Path);

    /// The nearest program that started this one, when it is another program.
    [JsonIgnore]
    public string? StartedBy
    {
        get
        {
            var own = DisplayName;
            return Parents.Select(NameOf).FirstOrDefault(n => n.Length > 0 && !n.Equals(own, StringComparison.OrdinalIgnoreCase));
        }
    }
}

public sealed class Verdict
{
    [JsonPropertyName("action")] public string Action { get; set; } = "";
    [JsonPropertyName("policy")] public int? Policy { get; set; }
    [JsonPropertyName("policy_name")] public string? PolicyName { get; set; }
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("kill_switch")] public bool? KillSwitch { get; set; }
    [JsonPropertyName("rule")] public string? Rule { get; set; }
    [JsonPropertyName("matched")] public bool Matched { get; set; }
    [JsonPropertyName("dns_server")] public string? DnsServer { get; set; }
    /// The router's policy that carries it, at a saved router.
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    /// The name of the saved router it is handed to.
    [JsonPropertyName("via")] public string? Via { get; set; }
    /// Where it was decided: "away", else the saved router's name.
    [JsonPropertyName("place")] public string? Place { get; set; }

    /// A test's answer in words.
    public string Describe(ClientConfig config)
    {
        if (!Matched) return Tr.T("No policy matches it. It goes out directly.");
        // The policy and what took the connection: "Policy “Work” (all traffic)".
        var who = (string.IsNullOrEmpty(PolicyName) ? Tr.T("A policy") : Tr.F($"Policy \u201c{PolicyName}\u201d"))
            + Rule switch { null or "" => "", "app" => Tr.T(" (the program itself)"), "all" => Tr.T(" (all traffic)"), var r => Tr.F($" (rule {r})") };
        // For a saved router, the policy's own tunnels can follow the
        // router's: they do not lead to it.
        var router = string.IsNullOrEmpty(Via) ? null : Via;
        var tunnels = string.Join(Tr.T(", then "), Tunnels.Select(config.TunnelLabel));
        var fallback = KillSwitch == true ? Tr.T(" When no tunnel works, it is blocked.") : Tr.T(" When no tunnel works, it goes out directly.");
        var what = Action switch
        {
            Words.Block => Tr.F($"{who} blocks it."),
            Words.Direct => Tr.F($"{who} sends it out directly."),
            "router" => string.IsNullOrEmpty(RouterPolicy) ? Tr.F($"{who} leaves it to the router.") : Tr.F($"{who} hands it to the router\u2019s policy \u201c{RouterPolicy}\u201d."),
            _ when Tunnels.Count == 0 => router is null ? Tr.F($"{who} has no tunnel to send it through.") : Tr.F($"{who} is for the router \u201c{router}\u201d, but has no tunnel to it."),
            _ => (router is null ? Tr.F($"{who} sends it through {tunnels}.") : Tr.F($"{who} is for the router \u201c{router}\u201d and tries {tunnels}.")) + fallback,
        };
        return what + (string.IsNullOrEmpty(Place) || Place == "away" ? "" : "\n" + Tr.F($"Decided for the network of \u201c{Place}\u201d."));
    }
}

/// One decided connection.
public sealed class FlowRecord
{
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    [JsonPropertyName("network")] public string Network { get; set; } = "";
    [JsonPropertyName("app")] public AppInfo App { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("dst")] public string Dst { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    /// The reverse DNS name of an address no lookup named, when a rule with
    /// matchReverseDNS had it looked up.
    [JsonPropertyName("reverse_name")] public string? ReverseName { get; set; }
    [JsonPropertyName("verdict")] public Verdict Verdict { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("via")] public string Via { get; set; } = "";
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// A name lookup (DNS) the helper answered, not a connection: Dst is
    /// the server the program asked, Via where the question went.
    [JsonPropertyName("lookup")] public bool? Lookup { get; set; }
    /// The addresses in a lookup's reply.
    [JsonPropertyName("answers")] public List<string>? Answers { get; set; }
    [JsonIgnore] public bool IsLookup => Lookup == true;
    /// The program gave up on this attempt while it was being opened,
    /// usually because another attempt (another address) connected
    /// first. Not a failure.
    [JsonPropertyName("abandoned")] public bool? Abandoned { get; set; }
    [JsonIgnore] public bool IsAbandoned => Abandoned == true;
    /// The connection opened and the program sent something, but nothing
    /// has come back for a while: the far side is silent.
    [JsonPropertyName("no_answer")] public bool? NoAnswer { get; set; }
    [JsonIgnore] public bool HasNoAnswer => NoAnswer == true;
    /// How long the helper took to answer the program, in milliseconds.
    [JsonPropertyName("took_ms")] public long? TookMs { get; set; }
    /// "120 ms" or "2.3 s"; null when not known.
    [JsonIgnore] public string? Took => TookMs is not { } ms ? null : ms < 1000 ? Tr.F($"{ms} ms") : Tr.F($"{(ms / 1000.0).ToString("0.0", CultureInfo.InvariantCulture)} s");
    /// Snake opened the connection (HTTPS interception).
    [JsonPropertyName("intercepted")] public bool? Intercepted { get; set; }
    /// The way it went, in the phrases of PolicyWay.Text (null: a lookup,
    /// or an older helper).
    [JsonPropertyName("way")] public string? Way { get; set; }
    /// It went on this device's own session with the router policy's
    /// server, not through the router.
    [JsonPropertyName("straight")] public bool? Straight { get; set; }
    /// What the requests in an opened connection name it by (Exchange.Conn).
    [JsonPropertyName("conn")] public long? Conn { get; set; }

    /// A key for each record's row (records in the helper's order, oldest
    /// first), named by what the record is and never by its place: the
    /// helper drops the oldest records as new ones come in. Records alike
    /// in every named part are told apart by a count from the oldest. The
    /// Mac's rule (ActivityRow).
    public static List<string> RowKeys(IEnumerable<FlowRecord> oldestFirst)
    {
        var seen = new Dictionary<string, int>();
        return oldestFirst.Select(r =>
        {
            var key = string.Join('|', r.Time.UtcTicks, r.Network, r.App.Pid, r.Dst, r.Name, r.IsLookup ? "l" : "c");
            var n = seen.GetValueOrDefault(key);
            seen[key] = n + 1;
            return n == 0 ? key : $"{key}|{n}";
        }).ToList();
    }
}

/// How one policy's connections go right now (snake-core daemon.PolicyWay).
/// The helper words Text in the one set of phrases every app shows:
/// "Connected to tunnel “Home WG”", "Connected through router “Home” to
/// “Snakey Tunnel”", "Connected straight to the server of “Snakey Tunnel”",
/// "Connecting to tunnel “Home WG”", "Not tunnelled", "Blocked", "Paused", "Off".
public sealed class PolicyWay
{
    [JsonPropertyName("id")] public int Id { get; set; }
    /// tunnel, router, server, connecting, direct, block, paused or off.
    [JsonPropertyName("state")] public string State { get; set; } = "";
    [JsonPropertyName("tunnel")] public string? Tunnel { get; set; }
    [JsonPropertyName("router")] public string? Router { get; set; }
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    [JsonPropertyName("text")] public string Text { get; set; } = "";
}

/// The live way lines of the Policies and Activity pages.
public static class PolicyWays
{
    /// How a policy's connections go right now, or null when the helper
    /// does not say. A switch just turned off shows "Off" at once; one
    /// just turned on shows "Connecting" until the helper's next word.
    public static string? Line(Policy p, ClientConfig c, HelperStatus? s, int? profile)
    {
        if (!c.FolderOn(p)) return Tr.T("Off: its folder is off");
        if (!c.SwitchOn(p.Id, profile)) return Tr.T("Off");
        if (s is null || s.Stopped == true) return null;
        if (s.Paused is not null) return Tr.T("Paused");
        var way = s.Policies?.FirstOrDefault(w => w.Id == p.Id);
        if (way is null) return null;
        return way.State == "off" ? Tr.T("Connecting") : Tr.Said(way.Text);
    }

    /// The helper's phrase for the way a connection went; null for a
    /// lookup, a failure, an abandoned try or an older helper.
    public static string? Went(FlowRecord r) =>
        r.IsLookup || r.IsAbandoned || !string.IsNullOrEmpty(r.Error) || string.IsNullOrEmpty(r.Way) ? null : r.Way;
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static T Read<T>(string text) where T : class =>
        JsonSerializer.Deserialize<T>(text, Options) ?? throw new JsonException("the answer was empty");

    public static string Write<T>(T value) => JsonSerializer.Serialize(value, Options);
}
