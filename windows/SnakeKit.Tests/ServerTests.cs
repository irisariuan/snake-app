using System.Text.Json.Nodes;
using SnakeKit;
using Xunit;

public class ServerTests
{
    /// Every field of the helper's answer comes back in a save: one that
    /// is missing would be switched off (config.Server replaces it all).
    [Fact]
    public void ASaveSendsBackEverythingTheHelperSent()
    {
        var sent = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "server.json"));
        var view = Json.Read<ServerView>(sent);
        var back = JsonNode.Parse(Json.Write(view.Config!))!.AsObject();
        var was = JsonNode.Parse(sent)!["config"]!.AsObject();
        // What the helper leaves out when it is empty is sent as empty.
        void Same(JsonObject w, JsonObject b, string at)
        {
            foreach (var (key, value) in w)
            {
                if (value is JsonObject o) Same(o, b[key]!.AsObject(), $"{at}{key}.");
                else Assert.True(JsonNode.DeepEquals(value, b[key]), at + key);
            }
        }
        Same(was, back, "");
        Assert.Equal("Connected over Mamba", view.Status.Sessions[0].Text);
        Assert.Equal("198.18.0.2", view.Gateway.Dns);
        Assert.True(view.Serving.Awake);
        Assert.Equal(Json.Write(view.Config!), Json.Write(view.Config!.Copy()));
    }

    [Fact]
    public void AHelperWithoutAServerAnswersNull()
    {
        var v = Json.Read<ServerView>("""{"config":null,"status":{"on":false,"running":false,"sessions":null}}""");
        Assert.Null(v.Config);
        Assert.Empty(v.Status.Sessions);
        // It would start with Mamba and Viper.
        Assert.Equal(["UDP 7443", "UDP 4443"], new ServerConfig().Protocols.Select(p => p.PortText));
    }

    [Fact]
    public void States()
    {
        Assert.Equal("Starting…", ServerView.State(true, new ServerStatus()));
        Assert.Equal("Port in use", ServerView.State(true, new ServerStatus { On = true, Error = "port in use" }));
        Assert.Equal("On", ServerView.State(true, new GatewayStatus { On = true, Running = true }));
        Assert.Equal("Off", ServerView.State(false, new ServerStatus { On = true, Running = true }));
    }

    [Fact]
    public void ProfileFiles()
    {
        Assert.Equal("-a-b.ovpn", new VpnProfile { Name = "../a:b" }.FileName);
        Assert.Equal("client.ovpn", new VpnProfile { Name = " . " }.FileName);
        // As snake-core's tunnelName.
        foreach (var (name, file) in new[]
        {
            ("Tab", "Tab"), ("Old TV", "Old-TV"), ("Johns-Android-Phone", "Johns-Android-P"), ("Müller", "M-ller"), ("電視", "client"), ("..a/b", "a-b"), ("Living room TV 2", "Living-room-TV"),
        })
            Assert.Equal(file + ".conf", new VpnProfile { Vpn = ServerVpn.WireGuard, Name = name }.FileName);
        var path = Path.Combine(Path.GetTempPath(), $"snake-{Guid.NewGuid()}.ovpn");
        try
        {
            File.WriteAllText(path, "a longer text from before");
            new VpnProfile { Profile = "key" }.WriteTo(path);
            Assert.Equal("key", File.ReadAllText(path));
            if (OperatingSystem.IsWindows())
            {
                var rules = new FileInfo(path).GetAccessControl();
                Assert.True(rules.AreAccessRulesProtected);
                Assert.Equal(3, rules.GetAccessRules(true, true, typeof(System.Security.Principal.SecurityIdentifier)).Count);
            }
            else Assert.Equal(UnixFileMode.UserRead | UnixFileMode.UserWrite, File.GetUnixFileMode(path));
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void NamesAreOneSet()
    {
        var c = new ServerConfig { Gateway = new() { Devices = [new() { Name = "TV", Address = "192.168.1.5" }] } };
        Assert.True(c.NameTaken(" tv "));
        Assert.False(c.NameTaken("Phone"));
    }

    [Fact]
    public void PairingStates()
    {
        var p = Json.Read<ServerPairing>("""{"id":"a","state":"icons","icons":[{"n":3,"name":"Sidewinder"}],"nearby":true,"until":1766300000000}""");
        Assert.True(p is { IsOver: false, Nearby: true, Icons.Count: 1 });
        Assert.True(Json.Read<ServerPairing>("""{"id":"a","state":"new"}""").IsOver);
        Assert.True(p.Enter.Count == 0 && p.Older is null && !p.OlderRefused);
        var n = Json.Read<ServerPairing>("""{"id":"a","state":"waiting","enter":[{"n":3,"color":2,"name":"Green Sidewinder"}],"older":{"from":"10.0.0.9","icons":[{"n":0,"name":"Fork"}]},"older_refused":true,"older_again":true,"nearby":true}""");
        Assert.True(n.Enter[0].N == 3 && n.Enter[0].Color == 2 && n.OlderAgain && n.Older!.From == "10.0.0.9" && n.Older.Icons[0].Name == "Fork" && n.OlderRefused);
    }

    [Fact]
    public void DeviceCodes()
    {
        var pin = "sha256:" + Convert.ToBase64String(Enumerable.Repeat((byte)7, 32).ToArray()).TrimEnd('=');
        string Code(string json) => Snakey.DevicePrefix + System.Buffers.Text.Base64Url.EncodeToString(System.Text.Encoding.UTF8.GetBytes(json));
        var full = Code($$"""{"v":1,"name":"Phone??>","pin":"{{pin}}","mamba_key":"k"}""");
        var d = Snakey.DeviceIn($"Here: {full[..30]}\n{full[30..]} ");
        Assert.True(d is { Name: "Phone??>", MambaKey: "k" } && d.Pin == pin);
        Assert.True(Snakey.DeviceIn(pin) is { Name: "" });
        Assert.Null(Snakey.DeviceIn(Code($$"""{"v":2,"pin":"{{pin}}"}""")));
        Assert.Null(Snakey.DeviceIn(Code("""{"v":1,"pin":"sha256:short"}""")));
        Assert.Null(Snakey.DeviceIn(Snakey.DevicePrefix + "not base64!"));
        Assert.Null(Snakey.DeviceIn("snakey-invite:abc"));
        // The code a tunnel shows is one the other side reads.
        var shown = Snakey.CodeOf("Ann's PC??>", pin, "k=")!;
        Assert.DoesNotContain(shown, c => "+/= ".Contains(c));
        Assert.True(Snakey.DeviceIn(shown) is { Name: "Ann's PC??>", MambaKey: "k=" } back && back.Pin == pin);
        Assert.True(Snakey.DeviceIn(Snakey.CodeOf("", pin, null)) is { Name: "", MambaKey: "" });
        Assert.Null(Snakey.CodeOf("a", "sha256:short", null));
    }

    [Fact]
    public void AnUntouchedFormChangesNothing()
    {
        var c = new ServerConfig { On = true, Cert = "x", Port = 4443, MambaPort = 7443, Congestion = "none", Routes = ["192.168.1.0/24", "10.0.0.0/8"] };
        var after = c.Copy();
        new ServerSettings(c).Apply(after);
        Assert.Equal(Json.Write(c), Json.Write(after));
        Assert.Null(new ServerSettings(c).Problem);
    }

    [Fact]
    public void ANewServersFormShowsItsDefaults()
    {
        var c = new ServerConfig();
        var s = new ServerSettings(c);
        Assert.True(s is { Mamba: true, Viper: true, Cobra: false, Boa: false, Problem: null });
        s.Apply(c);
        Assert.True(c is { Port: 4443, MambaPort: 7443, CobraPort: 0 });
    }

    /// The port of a server that is off is free for another one.
    [Fact]
    public void PortsOfServersThatAreOff()
    {
        var c = new ServerConfig { MambaPort = ServerOpenVpn.DefaultPort, WireGuard = new() { Port = ServerOpenVpn.DefaultPort } };
        string? Problem(bool snakey, bool openVpn, bool wireGuard)
        {
            (c.On, c.OpenVpn.On, c.WireGuard.On) = (snakey, openVpn, wireGuard);
            return new ServerSettings(c).Problem;
        }
        Assert.Null(Problem(false, false, false));
        Assert.Null(Problem(false, false, true));
        Assert.Equal("Mamba already uses UDP port 1194. Give WireGuard another.", Problem(true, false, true));
        Assert.Equal("OpenVPN already uses UDP port 1194. Give WireGuard another.", Problem(false, true, true));
        Assert.Equal("Mamba already uses UDP port 1194. Give OpenVPN another.", Problem(true, true, false));
    }

    [Fact]
    public void WireGuardClients()
    {
        var v = Json.Read<ServerView>("""{"config":{"on":false,"gateway":{"on":false},"openvpn":{"on":false},"wireguard":{"on":true,"last_address":"10.97.0.3","clients":[{"name":"Reader","public_key":"K","address":"10.97.0.2"}]}},"wireguard":{"on":true,"running":true,"connected":[{"name":"Reader","from":"198.51.100.4:6000","rx":1}]}}""");
        var c = v.Config!;
        Assert.Equal("Reader", v.WireGuard!.Connected[0].Name);
        Assert.True(c.ServesAny && c.NameTaken("reader"));
        Assert.Contains("\"last_address\":\"10.97.0.3\"", Json.Write(c));
        var client = Assert.Single(c.ClientsOf(ServerVpn.WireGuard));
        Assert.Equal(new VpnClient(ServerVpn.WireGuard, "K", "Reader", "10.97.0.2"), client);
        c.Remove(client);
        Assert.Empty(c.WireGuard.Clients);
        Assert.Null(Json.Read<ServerView>("{}").WireGuard);
    }

    [Fact]
    public void FormProblems()
    {
        var s = new ServerSettings(new ServerConfig()) { Port = "7443" };
        Assert.Equal("Mamba already uses UDP port 7443. Give Viper another.", s.Problem);
        s.Viper = false;
        s.Boa = true; // TCP: no clash with Mamba
        Assert.Null(s.Problem);
        s.Cobra = true;
        Assert.Equal("Boa already uses TCP port 7443. Give Cobra another.", s.Problem);
        s.CobraPort = "7445";
        Assert.Equal("Pairing already uses TCP port 7445. Give Cobra another.", s.Problem);
        s.CobraPort = "+5";
        Assert.Equal("Cobra needs a port from 1 to 65535.", s.Problem);
        s.Cobra = false;
        s.Mtu = "9000";
        Assert.Contains("576", s.Problem);
        s.Mtu = "";
        s.Host = "home.example.org:7443";
        Assert.NotNull(s.Problem);
        s.Host = "2001:db8::1";
        Assert.Null(s.Problem);
        s.Mamba = s.Boa = false;
        Assert.Equal("Turn on at least one protocol.", s.Problem);
    }

    /// Krait alone: no host, no port, but a meeting point.
    [Fact]
    public void Krait()
    {
        var c = new ServerConfig();
        var s = new ServerSettings(c) { Mamba = false, Viper = false, Krait = true };
        Assert.Equal("Krait needs a meeting point. Enter its address, such as https://meet.example.org.", s.Problem);
        foreach (var bad in new[] { "meet.example.org", "https://", "https://a b", "ftp://meet.example.org", "/tmp/x" })
        {
            s.KraitMeet = bad;
            Assert.Contains("whole address", s.Problem);
        }
        s.KraitMeet = " https://meet.example.org ";
        s.KraitStun = "stun.example.org:3478, ";
        Assert.Null(s.Problem);
        s.Apply(c);
        Assert.True(c is { Krait: true, KraitMeet: "https://meet.example.org", IsNew: false });
        Assert.Equal(["stun.example.org:3478"], c.KraitStun);
        Assert.Equal([new ServerProtocol(SnakeyProtocol.Krait, null)], c.Protocols);
        Assert.Contains("no port", c.PortsNote("this computer"));
        c.MambaPort = 7443;
        Assert.Contains("router: UDP 7443. Krait", c.PortsNote("this computer"));
        var v = Json.Read<ServerView>("""{"status":{"on":true,"running":true,"krait":true,"krait_online":true,"krait_room":"r"}}""");
        Assert.True(v.Status is { Krait: true, KraitOnline: true, KraitRoom: "r" });
        Assert.Null(Json.Read<ServerView>("{}").Status.Krait);
    }
}

public class ServerEditsTests
{
    /// Runs a test as on the app's UI thread: what follows an await comes
    /// back to the same thread, in order.
    private sealed class OneThread : SynchronizationContext
    {
        public readonly System.Collections.Concurrent.BlockingCollection<(SendOrPostCallback work, object? with)> Line = [];

        public override void Post(SendOrPostCallback d, object? state) => Line.Add((d, state));
    }

    private static void OnOneThread(Func<Task> test)
    {
        var before = SynchronizationContext.Current;
        var ui = new OneThread();
        SynchronizationContext.SetSynchronizationContext(ui);
        try
        {
            var run = test();
            while (!run.IsCompleted)
            {
                Assert.True(ui.Line.TryTake(out var next, TimeSpan.FromSeconds(10)), "nothing happens any more");
                next.work(next.with);
            }
            run.GetAwaiter().GetResult();
        }
        finally { SynchronizationContext.SetSynchronizationContext(before); }
    }

    /// A helper that refuses hosts called "bad".
    private sealed class Far
    {
        public ServerConfig Config = new();
        public ServerView? Screen;
        public int Writes;
        /// Saved, but it does not start.
        public bool PortTaken;
        public bool Down;
        /// Runs once while the helper reads.
        public Action? Meanwhile;
        /// Counts the setups, as the helper does. Null: an older one.
        public int? Revision;
        public readonly ServerEdits Edits;

        public Far() => Edits = new ServerEdits(v => Screen = v, Read, Write, Remove, e => e.Message);

        private async Task<ServerView> Read()
        {
            var v = View();
            (var now, Meanwhile) = (Meanwhile, null);
            now?.Invoke();
            await Task.Yield();
            return Down ? throw new HelperException("down") : v;
        }

        private async Task<ServerView> Write(ServerConfig c, string? from)
        {
            Writes++;
            await Task.Yield();
            if (Down) throw new HelperException("down");
            if (from is not null && from != View().Revision) throw new HelperException("the server's settings changed meanwhile: read them again and redo the change");
            if (c.Host == "bad") throw new HelperException("bad host");
            Config = c.Copy();
            Revision++;
            return PortTaken ? throw new HelperException("port in use") : View();
        }

        private async Task<ServerView> Remove(ServerVpn vpn, string name)
        {
            await Task.Yield();
            foreach (var c in Config.ClientsOf(vpn).Where(c => c.Name == name)) Config.Remove(c);
            return View();
        }

        private ServerView View() => new() { Config = Config.Copy(), Revision = Revision is { } r ? $"r{r}" : null };
    }

    [Fact]
    public void AChangeShowsAtOnceAndKeepsWhatTheHelperAdded() => OnOneThread(async () =>
    {
        var far = new Far();
        await far.Edits.Refresh();
        // Paired since the app last read.
        far.Config.Devices = [new() { Name = "Phone", Pin = "p" }];
        var saving = far.Edits.Add(c => c.On = true);
        Assert.True(far.Screen!.Config!.On);
        Assert.Equal(new(true, null), await saving);
        Assert.True(far.Config is { On: true, Devices.Count: 1 });
        Assert.Equal(Json.Write(far.Config), Json.Write(far.Screen!.Config!));
        Assert.Equal(0, far.Edits.Waiting);
    });

    /// A device pairs just after the app has read the setup it changes.
    [Fact]
    public void ADevicePairedMeanwhileStays() => OnOneThread(async () =>
    {
        var far = new Far { Revision = 1 };
        await far.Edits.Refresh();
        far.Meanwhile = () =>
        {
            far.Config.Devices.Add(new() { Name = "Phone", Pin = "p" });
            far.Revision = 2;
        };
        Assert.Equal(new(true, null), await far.Edits.Add(c => c.On = true));
        Assert.Equal(2, far.Writes);
        Assert.True(far.Config is { On: true, Devices.Count: 1 });
        Assert.Equal(Json.Write(far.Config), Json.Write(far.Screen!.Config!));
    });

    /// One that never keeps still is told, not asked for ever.
    [Fact]
    public void ASetupThatKeepsChanging() => OnOneThread(async () =>
    {
        var far = new Far { Revision = 1 };
        await far.Edits.Refresh();
        void Change()
        {
            far.Revision++;
            far.Meanwhile = Change;
        }
        far.Meanwhile = Change;
        var end = await far.Edits.Add(c => c.On = true);
        Assert.False(end.Saved);
        Assert.Equal(ServerEdits.Tries, far.Writes);
        Assert.False(far.Screen!.Config!.On);
    });

    [Fact]
    public void ARefusalTakesOnlyItsOwnChangeAway() => OnOneThread(async () =>
    {
        var far = new Far();
        await far.Edits.Refresh();
        var bad = far.Edits.Add(c => c.Host = "bad");
        var good = far.Edits.Add(c => c.On = true);
        Assert.Equal("bad", far.Screen!.Config!.Host);
        await far.Edits.Settled();
        Assert.Equal(new(false, "bad host"), await bad);
        Assert.Equal(new(true, null), await good);
        Assert.True(far.Screen!.Config is { Host: "", On: true } && far.Config.On);
    });

    [Fact]
    public void SavedButNotStarted() => OnOneThread(async () =>
    {
        var far = new Far { PortTaken = true };
        await far.Edits.Refresh();
        Assert.Equal(new(true, "port in use"), await far.Edits.Add(c => c.On = true));
        Assert.True(far.Screen!.Config!.On);
    });

    [Fact]
    public void AReadingOlderThanAChangeIsNotShown() => OnOneThread(async () =>
    {
        var far = new Far();
        await far.Edits.Refresh();
        far.Meanwhile = () => _ = far.Edits.Add(c => c.On = true);
        await far.Edits.Refresh();
        Assert.True(far.Screen!.Config!.On);
        await far.Edits.Settled();
        Assert.True(far.Screen!.Config!.On);
        Assert.Equal(1, far.Writes);
    });

    [Fact]
    public void AHelperThatWentAway() => OnOneThread(async () =>
    {
        var far = new Far();
        await far.Edits.Refresh();
        far.Down = true;
        Assert.Equal(new(false, "down\n\n" + EditLine<ServerView>.Unsure), await far.Edits.Add(c => c.On = true));
        Assert.False(far.Screen!.Config!.On);
        await Assert.ThrowsAsync<HelperException>(far.Edits.Refresh);
        Assert.Null(far.Screen);
    });

    [Fact]
    public void RemovingAClientIsACallOfItsOwn() => OnOneThread(async () =>
    {
        var far = new Far();
        far.Config.OpenVpn.Clients = [new() { Name = "A", Cn = "c1" }];
        await far.Edits.Refresh();
        var going = far.Edits.RemoveClient(new(ServerVpn.OpenVpn, "c1", "A"));
        Assert.Empty(far.Screen!.Config!.OpenVpn.Clients);
        Assert.True((await going).Saved);
        Assert.Equal(0, far.Writes);
        Assert.Empty(far.Screen!.Config!.OpenVpn.Clients);
    });
}
