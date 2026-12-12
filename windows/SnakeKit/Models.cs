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
}

public enum PolicyKind { Tunnel, Direct, Block }

public sealed class Tunnel
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("type")] public string Type { get; set; } = TunnelType.WireGuard;
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;
    [JsonPropertyName("conf")] public string Conf { get; set; } = "";
    [JsonPropertyName("username")] public string? Username { get; set; }
    [JsonPropertyName("password")] public string? Password { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsOpenVPN => Type == TunnelType.OpenVPN;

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
    [JsonPropertyName("action")] public string? Action { get; set; }
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("kill_switch")] public bool? KillSwitch { get; set; }
    [JsonPropertyName("router_policy")] public string? RouterPolicy { get; set; }
    [JsonPropertyName("apps")] public List<string> Apps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("exclude_apps")] public List<string> ExcludeApps { get; set => field = value ?? []; } = [];
    [JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    [JsonPropertyName("asns")] public List<int> Asns { get; set => field = value ?? []; } = [];
    [JsonPropertyName("cidrs")] public List<string> Cidrs { get; set => field = value ?? []; } = [];
    [JsonPropertyName("lists")] public List<string> Lists { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// What the policy does; no action in the file means "tunnel".
    [JsonIgnore]
    public PolicyKind Kind
    {
        get => Action switch { "direct" => PolicyKind.Direct, "block" => PolicyKind.Block, _ => PolicyKind.Tunnel };
        set => Action = value switch { PolicyKind.Direct => "direct", PolicyKind.Block => "block", _ => null };
    }
}

public sealed class RuleList
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("description")] public string? Description { get; set; }
    [JsonPropertyName("source")] public string? Source { get; set; }
    [JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    [JsonPropertyName("asns")] public List<int> Asns { get; set => field = value ?? []; } = [];
    [JsonPropertyName("cidrs")] public List<string> Cidrs { get; set => field = value ?? []; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// The home router of connected mode: its public key, saved when the
/// person chose it.
public sealed class RouterLink
{
    [JsonPropertyName("key")] public string Key { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("port")] public int? Port { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public sealed class ClientConfig
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("mode")] public string Mode { get; set; } = SnakeKit.Mode.Isolated;
    [JsonPropertyName("tunnels")] public List<Tunnel> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("policies")] public List<Policy> Policies { get; set => field = value ?? []; } = [];
    [JsonPropertyName("rule_lists")] public List<RuleList> RuleLists { get; set => field = value ?? []; } = [];
    [JsonPropertyName("router")] public RouterLink? Router { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// A copy that shares nothing with this one, for editing.
    public ClientConfig Copy() => Json.Read<ClientConfig>(Json.Write(this));
}

public sealed class RouterPolicy
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("tag")] public int Tag { get; set; }
    [JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("restricted")] public bool? Restricted { get; set; }
}

public sealed class HomeStatus
{
    public const string Off = "off", Away = "away", Found = "found", Home = "home";

    [JsonPropertyName("state")] public string State { get; set; } = Off;
    [JsonPropertyName("router")] public string? Router { get; set; }
    [JsonPropertyName("key")] public string? Key { get; set; }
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
    [JsonPropertyName("running")] public bool Running { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
    [JsonPropertyName("last_handshake")] public DateTimeOffset? LastHandshake { get; set; }
    [JsonPropertyName("rx")] public ulong Rx { get; set; }
    [JsonPropertyName("tx")] public ulong Tx { get; set; }

    [JsonIgnore]
    public string ShortState =>
        !string.IsNullOrEmpty(Error) ? Error! : !Running ? "Off" : LastHandshake is null ? "Waiting for the server" : "Connected";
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
    [JsonPropertyName("home")] public HomeStatus? Home { get; set; }
    [JsonPropertyName("stats")] public Totals Stats { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("unsupported")] public List<string> Unsupported { get; set => field = value ?? []; } = [];

    [JsonIgnore]
    public string ModeText => Mode != SnakeKit.Mode.Connected ? "Isolated" : Home?.State switch
    {
        HomeStatus.Home => "Connected, at home",
        HomeStatus.Found => "Connected, router not chosen yet",
        _ => "Connected, away from home",
    };

    /// True when a tunnel the policies use is not working (and the
    /// device is not at home, where the router carries the traffic).
    [JsonIgnore]
    public bool Trouble => Home?.State != HomeStatus.Home && Tunnels.Any(t => !t.Running || !string.IsNullOrEmpty(t.Error));
}

/// The program behind a connection.
public sealed class AppInfo
{
    [JsonPropertyName("pid")] public int? Pid { get; set; }
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("id")] public string? Id { get; set; }
    [JsonPropertyName("parents")] public List<string> Parents { get; set => field = value ?? []; } = [];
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
}

/// One decided connection.
public sealed class FlowRecord
{
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    [JsonPropertyName("network")] public string Network { get; set; } = "";
    [JsonPropertyName("app")] public AppInfo App { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("dst")] public string Dst { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("verdict")] public Verdict Verdict { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("via")] public string Via { get; set; } = "";
    [JsonPropertyName("error")] public string? Error { get; set; }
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
