namespace SnakeKit;

/// The sample server of the stand-in helper.
public sealed partial class DemoHelper
{
    private ServerConfig server = new()
    {
        On = true, Host = "home.example.org", Cert = "(sample)", Port = ServerConfig.DefaultPort, MambaPort = ServerConfig.DefaultMambaPort,
        Krait = true, KraitMeet = "https://meet.example.org",
        Devices =
        [
            new ServerDevice { Name = "Phone", Pin = "sha256:sample-phone", MambaKey = "(sample)", Address = "10.98.0.2" },
            new ServerDevice { Name = "Work Laptop", Pin = "sha256:sample-laptop", MambaKey = "(sample)", Address = "10.98.0.3" },
        ],
        Gateway = new ServerGateway { On = true, Devices = [new GatewayDevice { Name = "Living Room TV", Address = "192.168.50.31" }] },
        OpenVpn = new ServerOpenVpn { On = true, Clients = [new OpenVpnClient { Name = "Old Tablet", Cn = "c0123456789abcdef", Address = "10.99.0.2" }] },
        WireGuard = new ServerWireGuard { On = true, Clients = [new WireGuardClient { Name = "E-Reader", PublicKey = "(sample)", Address = "10.97.0.2" }] },
    };
    private ServerPairing? pairing;
    private int pairingAsked;

    public Task<ServerView> ServerAsync(CancellationToken ct = default)
    {
        var c = server.Copy();
        var v = new ServerView { Config = c };
        v.Status.On = v.Status.Running = c.On;
        v.Status.Krait = v.Status.KraitOnline = c.On && c.Krait;
        if (c.On && c.Krait) v.Status.KraitRoom = string.Concat(Enumerable.Repeat("0a1b2c3d", 8));
        if (c.On)
        {
            if (c.Host.Length == 0 && !c.Krait) v.Status.InviteError = "no host: enter the name or address devices reach this computer at";
            else v.Status.Invite = Snakey.InvitePrefix + "c2FtcGxlLWludml0ZQ";
            if (c.Devices.Count > 0) v.Status.Sessions = [new ServerSession { Device = c.Devices[0].Name, Transport = "mamba" }];
        }
        v.Gateway.On = v.Gateway.Running = c.Gateway.On;
        v.Gateway.Dns = "198.18.0.2";
        if (c.Gateway.On) v.Gateway.Address = "192.168.50.12";
        v.OpenVpn.On = v.OpenVpn.Running = c.OpenVpn.On;
        v.WireGuard = new VpnServerStatus { On = c.WireGuard.On, Running = c.WireGuard.On };
        v.Serving.Awake = c.ServesAny && !c.AllowSleep;
        return Task.FromResult(v);
    }

    public async Task<ServerView> SetServerAsync(ServerConfig config, string? revision, CancellationToken ct = default)
    {
        await Task.Delay(300, ct);
        var c = config.Copy();
        if (c.On && c.Cert.Length == 0) c.Cert = "(sample)";
        // As the helper does: a save never changes these clients.
        c.OpenVpn.Clients = server.OpenVpn.Clients;
        c.WireGuard.Clients = server.WireGuard.Clients;
        for (var i = 0; i < c.Devices.Count; i++)
            if (c.Devices[i].Address.Length == 0) c.Devices[i].Address = $"10.98.0.{i + 2}";
        server = c;
        return await ServerAsync(ct);
    }

    public Task<ServerPairing> ServerPairStartAsync(CancellationToken ct = default)
    {
        if (!server.On) throw new HelperException("switch the snakey server on first");
        pairingAsked = 0;
        return Now(new ServerPairing
        {
            // Always the same icons, so pictures match from run to run.
            Id = "demo-" + Guid.NewGuid(), State = ServerPairing.Waiting, Enter = [.. new PairPick[] { new(28, 3), new(3, 2), new(14, 1), new(40, 0), new(55, 4) }.Select(p => new PairJoin.Icon { N = p.N, Color = p.Color, Name = p.Name })], Addresses = ["192.168.50.12:7445"], Qr = Snakey.PairPrefix + "192.168.50.12:7445", Nearby = true,
        });
    }

    /// The device comes at the sixth look and enters the right icons. With
    /// SNAKE_OPEN=server-icons an older device comes at once, which compares
    /// them and always agrees; with server-pair none comes.
    public Task<ServerPairing> ServerPairStatusAsync(CancellationToken ct = default)
    {
        var p = pairing ?? throw new HelperException("no pairing in progress: start again");
        pairingAsked++;
        var open = Environment.GetEnvironmentVariable("SNAKE_OPEN");
        if (p.State == ServerPairing.Waiting && open == "server-icons")
        {
            p.Older = new() { From = "192.168.50.40", Icons = PairIcons(0, 9, 21, 28, 37, 48, 62) };
        }
        else if (p.State == ServerPairing.Other || (p.State == ServerPairing.Waiting && open != "server-pair" && pairingAsked >= 6))
        {
            p.State = ServerPairing.Done;
            p.Device = "Tablet";
            server.Devices.Add(new ServerDevice { Name = "Tablet", Pin = "sha256:sample-" + p.Id, Address = $"10.98.0.{server.Devices.Count + 2}" });
        }
        return Now(p);
    }

    public Task<ServerPairing> ServerPairAnswerAsync(string id, bool match, CancellationToken ct = default)
    {
        if (pairing is not { } p || p.Id != id) throw new HelperException("no pairing in progress: start again");
        p.State = match ? ServerPairing.Other : ServerPairing.Failed;
        (p.Icons, p.Older) = (p.Older?.Icons ?? [], null);
        if (!match) p.Error = "the icons differed, so nothing was paired";
        return Now(p);
    }

    public Task ServerPairCancelAsync(string id, CancellationToken ct = default)
    {
        if (pairing?.Id == id) pairing.State = ServerPairing.Canceled;
        return Task.CompletedTask;
    }

    /// The pairing now, and a copy of it as the answer.
    private Task<ServerPairing> Now(ServerPairing p)
    {
        pairing = p;
        return Task.FromResult(Json.Read<ServerPairing>(Json.Write(p)));
    }

    public async Task<VpnProfile> AddVpnClientAsync(ServerVpn vpn, string name, string host, CancellationToken ct = default)
    {
        await Task.Delay(300, ct);
        if (server.NameTaken(name)) throw new HelperException($"a device is already called \"{name}\"");
        var last = server.ClientsOf(vpn).Count + 2;
        var id = Guid.NewGuid().ToString("N");
        if (vpn == ServerVpn.OpenVpn) server.OpenVpn.Clients.Add(new OpenVpnClient { Name = name, Cn = "c" + id, Address = $"10.99.0.{last}" });
        else server.WireGuard.Clients.Add(new WireGuardClient { Name = name, PublicKey = id, Address = $"10.97.0.{last}" });
        var key = new string('A', 43) + "=";
        return new VpnProfile
        {
            Vpn = vpn, Name = name,
            Profile = vpn == ServerVpn.OpenVpn
                ? $"# Sample profile\nclient\nremote {host} 1194 udp\n"
                : $"[Interface]\nPrivateKey = {key}\nAddress = 10.97.0.{last}/32\nDNS = 198.18.0.2\n\n[Peer]\nPublicKey = {key}\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = {host}:51820\nPersistentKeepalive = 25\n",
        };
    }

    public Task<ServerView> RemoveVpnClientAsync(ServerVpn vpn, string name, CancellationToken ct = default)
    {
        foreach (var c in server.ClientsOf(vpn).Where(c => c.Name == name)) server.Remove(c);
        return ServerAsync(ct);
    }
}
