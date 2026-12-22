namespace SnakeKit;

/// The server's settings as a form edits them: numbers and lists are
/// text while they are typed. Apply changes only what the form shows,
/// so devices added meanwhile stay.
public sealed class ServerSettings
{
    public string Host { get; set; }
    public bool Mamba { get; set; }
    public string MambaPort { get; set; }
    public bool Cobra { get; set; }
    public string CobraPort { get; set; }
    public bool Krait { get; set; }
    /// The meeting point's address, https://…
    public string KraitMeet { get; set; }
    /// STUN servers, as host:port (none: the default).
    public string KraitStun { get; set; }
    public bool Viper { get; set; }
    public bool Boa { get; set; }
    /// Viper's UDP and Boa's TCP port.
    public string Port { get; set; }
    public bool Passthrough { get; set; }
    public bool Bbr { get; set; }
    public string Address { get; set; }
    /// Networks, separated by commas or spaces (none: everything).
    public string Routes { get; set; }
    public string Mtu { get; set; }
    public string GatewayInterface { get; set; }
    public string OpenVpnPort { get; set; }
    public bool OpenVpnTcp { get; set; }
    public string OpenVpnNetwork { get; set; }
    public string WireGuardPort { get; set; }
    public string WireGuardNetwork { get; set; }
    /// The servers that use their ports now.
    private readonly bool snakeyOn, openVpnOn, wireGuardOn;

    public ServerSettings(ServerConfig c)
    {
        Host = c.Host;
        // A server that was never switched on shows what it would start with.
        Mamba = c.MambaPort != 0 || c.IsNew;
        MambaPort = Shown(c.MambaPort, ServerConfig.DefaultMambaPort);
        Cobra = c.CobraPort != 0;
        CobraPort = Shown(c.CobraPort, ServerConfig.DefaultCobraPort);
        Krait = c.Krait;
        KraitMeet = c.KraitMeet;
        KraitStun = string.Join(", ", c.KraitStun);
        Viper = !c.NoViper;
        Boa = c.Ws;
        Port = Shown(c.Port, ServerConfig.DefaultPort);
        Passthrough = c.Passthrough;
        Bbr = c.Congestion == "bbr";
        Address = c.Address;
        Routes = string.Join(", ", c.Routes);
        Mtu = c.Mtu == 0 ? "" : c.Mtu.ToString();
        GatewayInterface = c.Gateway.Interface;
        OpenVpnPort = Shown(c.OpenVpn.Port, ServerOpenVpn.DefaultPort);
        OpenVpnTcp = c.OpenVpn.Tcp;
        OpenVpnNetwork = c.OpenVpn.Network;
        WireGuardPort = Shown(c.WireGuard.Port, ServerWireGuard.DefaultPort);
        WireGuardNetwork = c.WireGuard.Network;
        (snakeyOn, openVpnOn, wireGuardOn) = (c.On, c.OpenVpn.On, c.WireGuard.On);
    }

    /// The form as it is now, for a save that ends while it is edited on.
    public ServerSettings Copy() => (ServerSettings)MemberwiseClone();

    private static List<string> List(string text) => [.. text.Split([',', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries)];

    private static string Shown(int port, int normal) => (port != 0 ? port : normal).ToString();

    public void Apply(ServerConfig c)
    {
        c.Host = Host.Trim();
        c.MambaPort = Mamba ? Number(MambaPort) ?? 0 : 0;
        c.CobraPort = Cobra ? Number(CobraPort) ?? 0 : 0;
        c.Krait = Krait;
        c.KraitMeet = KraitMeet.Trim();
        c.KraitStun = List(KraitStun);
        c.NoViper = !Viper;
        c.Ws = Boa;
        c.Port = Number(Port) ?? ServerConfig.DefaultPort;
        c.Passthrough = Passthrough;
        c.Congestion = Bbr ? "bbr" : c.Congestion == "bbr" ? "" : c.Congestion;
        c.Address = Address.Trim();
        c.Routes = List(Routes);
        c.Mtu = Number(Mtu) ?? 0;
        c.Gateway.Interface = GatewayInterface.Trim();
        var port = Number(OpenVpnPort) ?? 0;
        c.OpenVpn.Port = port == ServerOpenVpn.DefaultPort && c.OpenVpn.Port == 0 ? 0 : port;
        c.OpenVpn.Tcp = OpenVpnTcp;
        c.OpenVpn.Network = OpenVpnNetwork.Trim();
        port = Number(WireGuardPort) ?? 0;
        c.WireGuard.Port = port == ServerWireGuard.DefaultPort && c.WireGuard.Port == 0 ? 0 : port;
        c.WireGuard.Network = WireGuardNetwork.Trim();
    }

    /// What is wrong with the form, or null. The helper checks the rest
    /// (addresses that overlap a network, for example).
    public string? Problem
    {
        get
        {
            if (HostProblem(Host) is { } host) return host;
            if (!(Mamba || Krait || Cobra || Viper || Boa)) return Tr.T("Turn on at least one protocol.");
            if (Krait && MeetProblem(KraitMeet) is { } meet) return meet;
            // Two programs cannot listen on one port of the same kind. A
            // server that is off does not hold its ports against another.
            // server: null is the snakey one.
            var used = new List<(string Kind, int Port, string Name, ServerVpn? Server, bool On)> { ("TCP", ServerConfig.PairPort, Tr.T("Pairing"), null, snakeyOn) };
            string? Take(string name, string text, string kind, ServerVpn? server = null)
            {
                if (Number(text) is not { } n || n is < 1 or > 65535) return Tr.F($"{name} needs a port from 1 to 65535.");
                var on = server switch { null => snakeyOn, ServerVpn.OpenVpn => openVpnOn, _ => wireGuardOn };
                foreach (var other in used)
                    if (other.Kind == kind && other.Port == n && (other.Server == server || other.On && on))
                        return Tr.F($"{other.Name} already uses {kind} port {n}. Give {name} another.");
                used.Add((kind, n, name, server, on));
                return null;
            }
            var wrong = (Mamba ? Take("Mamba", MambaPort, "UDP") : null)
                ?? (Viper ? Take("Viper", Port, "UDP") : null)
                ?? (Boa ? Take("Boa", Port, "TCP") : null)
                ?? (Cobra ? Take("Cobra", CobraPort, "TCP") : null)
                ?? Take("OpenVPN", OpenVpnPort, OpenVpnTcp ? "TCP" : "UDP", ServerVpn.OpenVpn)
                ?? Take("WireGuard", WireGuardPort, "UDP", ServerVpn.WireGuard);
            if (wrong is not null) return wrong;
            if (Mtu.Trim().Length > 0 && Number(Mtu) is not (>= 576 and <= 1372))
                return Tr.T("The packet size (MTU) goes from 576 to 1372. Leave it empty for the default.");
            return null;
        }
    }

    /// A host as the helper takes it: a name or an address, no port.
    public static string? HostProblem(string text)
    {
        var h = text.Trim();
        return h.Any(c => c == '/' || char.IsWhiteSpace(c)) || h.StartsWith('[') || h.Count(c => c == ':') == 1
            ? Tr.T("Write the address without https:// and without a port.")
            : null;
    }

    /// The meeting point's address. The helper checks it further, and
    /// takes http:// for one on the home network.
    private static string? MeetProblem(string text)
    {
        var url = text.Trim();
        if (url.Length == 0) return Tr.T("Krait needs a meeting point. Enter its address, such as https://meet.example.org.");
        return !url.Any(char.IsWhiteSpace) && Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme is "https" or "http" && u.Host.Length > 0
            ? null : Tr.T("Write the meeting point’s whole address, such as https://meet.example.org.");
    }

    private static int? Number(string text) =>
        int.TryParse(text.Trim(), System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var n) ? n : null;
}
