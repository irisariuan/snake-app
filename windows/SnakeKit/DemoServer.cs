namespace SnakeKit;

/// The sample server of the stand-in helper.
public sealed partial class DemoHelper
{
    private ServerConfig server = new()
    {
        On = true, Host = "home.example.org", Cert = "(sample)", Port = ServerConfig.DefaultPort, MambaPort = ServerConfig.DefaultMambaPort,
        Devices =
        [
            new ServerDevice { Name = "Phone", Pin = "sha256:sample-phone", MambaKey = "(sample)", Address = "10.98.0.2" },
            new ServerDevice { Name = "Work Laptop", Pin = "sha256:sample-laptop", MambaKey = "(sample)", Address = "10.98.0.3" },
        ],
        Gateway = new ServerGateway { On = true, Devices = [new GatewayDevice { Name = "Living Room TV", Address = "192.168.50.31" }] },
        OpenVpn = new ServerOpenVpn { On = true, Clients = [new OpenVpnClient { Name = "Old Tablet", Cn = "c0123456789abcdef", Address = "10.99.0.2" }] },
    };
    private ServerPairing? pairing;
    private int pairingAsked;

    public Task<ServerView> ServerAsync(CancellationToken ct = default)
    {
        var c = server.Copy();
        var v = new ServerView { Config = c };
        v.Status.On = v.Status.Running = c.On;
        if (c.On)
        {
            if (c.Host.Length == 0) v.Status.InviteError = "no host: enter the name or address devices reach this computer at";
            else v.Status.Invite = Snakey.InvitePrefix + "c2FtcGxlLWludml0ZQ";
            if (c.Devices.Count > 0) v.Status.Sessions = [new ServerSession { Device = c.Devices[0].Name, Transport = "mamba" }];
        }
        v.Gateway.On = v.Gateway.Running = c.Gateway.On;
        v.Gateway.Dns = "198.18.0.2";
        if (c.Gateway.On) v.Gateway.Address = "192.168.50.12";
        v.OpenVpn.On = v.OpenVpn.Running = c.OpenVpn.On;
        v.Serving.Awake = c.ServesAny && !c.AllowSleep;
        return Task.FromResult(v);
    }

    public async Task<ServerView> SetServerAsync(ServerConfig config, CancellationToken ct = default)
    {
        await Task.Delay(300, ct);
        var c = config.Copy();
        if (c.On && c.Cert.Length == 0) c.Cert = "(sample)";
        // As the helper does: a save never changes the OpenVPN clients.
        c.OpenVpn.Clients = server.OpenVpn.Clients;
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
            Id = "demo-" + Guid.NewGuid(), State = ServerPairing.Waiting, Addresses = ["192.168.50.12:7445"], Qr = Snakey.PairPrefix + "192.168.50.12:7445", Nearby = true,
        });
    }

    /// The device comes at the third look (at once with
    /// SNAKE_OPEN=server-icons) and always agrees.
    public Task<ServerPairing> ServerPairStatusAsync(CancellationToken ct = default)
    {
        var p = pairing ?? throw new HelperException("no pairing in progress: start again");
        pairingAsked++;
        var open = Environment.GetEnvironmentVariable("SNAKE_OPEN");
        if (p.State == ServerPairing.Waiting && open != "server-pair" && (open == "server-icons" || pairingAsked >= 3))
        {
            p.State = ServerPairing.IconsShown;
            // Always the same icons, so pictures match from run to run.
            p.Icons = new[] { 0, 9, 21, 28, 37, 48, 62 }.Select(n => new PairJoin.Icon { N = n, Name = PairingIcons.All[n].Name }).ToList();
        }
        else if (p.State == ServerPairing.Other)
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

    public async Task<OpenVpnProfile> AddOpenVpnClientAsync(string name, string host, CancellationToken ct = default)
    {
        await Task.Delay(300, ct);
        if (server.NameTaken(name)) throw new HelperException($"a device is already called \"{name}\"");
        server.OpenVpn.Clients.Add(new OpenVpnClient { Name = name, Cn = "c" + Guid.NewGuid().ToString("N"), Address = $"10.99.0.{server.OpenVpn.Clients.Count + 2}" });
        return new OpenVpnProfile { Name = name, Profile = $"# Sample profile\nclient\nremote {host} 1194 udp\n" };
    }

    public Task<ServerView> RemoveOpenVpnClientAsync(string name, CancellationToken ct = default)
    {
        server.OpenVpn.Clients.RemoveAll(c => c.Name == name);
        return ServerAsync(ct);
    }
}
