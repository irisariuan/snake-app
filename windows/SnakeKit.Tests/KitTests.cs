using SnakeKit;
using Xunit;

public class KitTests
{
    private static string Fixture(string name) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", name));

    [Fact]
    public void StatusFromTheHelper()
    {
        var s = Json.Read<HelperStatus>(Fixture("status.json"));
        Assert.Equal("isolated", s.Mode);
        Assert.Equal(2, s.Tunnels.Count);
        Assert.True(s.Tunnels[0].Running);
        // Go writes nine digits of a second.
        Assert.Equal(new DateTimeOffset(2026, 12, 12, 9, 40, 1, TimeSpan.Zero).AddTicks(1234567), s.Tunnels[0].LastHandshake);
        Assert.Equal("Connected", s.Tunnels[0].ShortState);
        Assert.Equal("OpenVPN tunnels are not supported yet", s.Tunnels[1].ShortState);
        Assert.Equal(3UL, s.Stats.Direct);
        Assert.Equal(2UL, s.Stats.Dns);
        Assert.True(s.Trouble);
        Assert.Equal("Not looking for routers", s.ModeText);
    }

    [Fact]
    public void EmptyListsAreNullInGo()
    {
        var s = Json.Read<HelperStatus>(Fixture("status-empty.json"));
        Assert.Empty(s.Tunnels);
        Assert.Empty(s.Unsupported);
        var c = Json.Read<ClientConfig>(Fixture("config-empty.json"));
        Assert.Empty(c.Tunnels);
        Assert.Empty(c.Policies);
        Assert.Empty(c.RuleLists);
        Assert.Null(System.Text.Json.JsonSerializer.Deserialize<List<FlowRecord>>(Fixture("records-empty.json"), Json.Options));
    }

    [Fact]
    public void HomeStatus()
    {
        var s = Json.Read<HelperStatus>(Fixture("status-home.json"));
        Assert.Equal(SnakeKit.HomeStatus.Home, s.Home!.State);
        Assert.NotEmpty(s.Home.Policies);
        Assert.Equal("At a saved router", s.ModeText);
        Assert.False(s.Trouble);
    }

    [Fact]
    public void ConfigRoundTripKeepsWhatTheAppDoesNotKnow()
    {
        var text = Fixture("config.json");
        var c = Json.Read<ClientConfig>(text);
        Assert.NotEmpty(c.Policies);
        var again = Json.Read<ClientConfig>(Json.Write(c));
        Assert.Equal(c.Policies.Count, again.Policies.Count);
        Assert.Equal(c.Tunnels[0].Conf, again.Tunnels[0].Conf);

        var extra = Json.Read<ClientConfig>("""{"version":1,"mode":"isolated","later":{"a":1},"policies":[{"id":1,"name":"p","enabled":true,"new_field":"x"}]}""");
        var written = Json.Write(extra);
        Assert.Contains("\"later\":{\"a\":1}", written);
        Assert.Contains("\"new_field\":\"x\"", written);

        var connected = Json.Read<ClientConfig>(Fixture("config-connected.json"));
        Assert.Equal(Mode.Connected, connected.Mode);
        Assert.False(string.IsNullOrEmpty(connected.Router?.Key));
    }

    [Fact]
    public void Records()
    {
        var recs = System.Text.Json.JsonSerializer.Deserialize<List<FlowRecord>>(Fixture("records.json"), Json.Options)!;
        Assert.NotEmpty(recs);
        Assert.Equal("github.com", recs[0].Name);
        Assert.Equal("Safari", recs[0].App.DisplayName);
        Assert.Equal("home", recs[0].Via);
    }

    [Fact]
    public void AppNames()
    {
        var a = new AppInfo { Path = @"C:\Windows\System32\curl.exe", Parents = [@"C:\Program Files\PowerShell\7\pwsh.exe", @"C:\Windows\explorer.exe"] };
        Assert.Equal("curl.exe", a.DisplayName);
        Assert.Equal("pwsh.exe", a.StartedBy);
        Assert.Null(new AppInfo { Path = @"C:\a\chrome.exe", Parents = [@"C:\a\CHROME.EXE"] }.StartedBy);
    }

    [Fact]
    public void PolicyKindAndNewPolicy()
    {
        var c = new ClientConfig();
        var p = c.NewPolicy();
        Assert.Equal(1, p.Id);
        Assert.True(p.KillSwitch);
        // Encrypted DNS is refused, as a default: the device-wide choice still wins over it.
        Assert.True(p.Leak!.BlockDot);
        Assert.True(p.Leak.BlockDoh);
        Assert.Null(p.Leak.OwnDot);
        Assert.Null(p.Leak.OwnDoh);
        Assert.Null(new ClientConfig { BlockDot = Words.Never }.Chosen(p.Leak).BlockDot);
        Assert.Equal(PolicyKind.Tunnel, p.Kind);
        p.Kind = PolicyKind.Block;
        Assert.Equal("block", p.Action);
        p.Kind = PolicyKind.Tunnel;
        Assert.Null(p.Action);
        Assert.DoesNotContain("action", Json.Write(p));
    }

    [Fact]
    public void TunnelIdsAndImport()
    {
        var c = new ClientConfig();
        var t = c.AddTunnel(@"C:\Users\me\Downloads\Tokyo (fast).conf", "[Interface]\n");
        Assert.Equal("tokyo-fast", t.Id);
        Assert.Equal(TunnelType.WireGuard, t.Type);
        var o = c.AddTunnel("Tokyo (fast).OVPN", "client\nauth-user-pass\n");
        Assert.Equal("tokyo-fast-2", o.Id);
        Assert.True(o.IsOpenVPN && o.AsksForSignIn && o.MissesSignIn);
        o.Username = "a"; o.Password = "b";
        Assert.False(o.MissesSignIn);
        Assert.False(new Tunnel { Type = TunnelType.OpenVPN, Conf = "auth-user-pass pass.txt\n" }.AsksForSignIn);
        Assert.Equal("tunnel", c.TunnelIdFor("???"));
        Assert.Equal("direct-2", c.TunnelIdFor("Direct"));
        Assert.Equal("block-2", c.TunnelIdFor("block"));
    }

    [Fact]
    public void LinesAndAsns()
    {
        Assert.Equal(["a", "b c"], Lines.Split(" a \r\n\r\n b c \n"));
        Assert.Equal([13335, 15169, 32934], Lines.Asns("13335, AS15169 as32934"));
        Assert.Equal([4200000000, 4294967295], Lines.Asns("4200000000 AS4294967295"));
        Assert.Null(Lines.Asns("4294967296"));
        Assert.Null(Lines.Asns("13335, x"));
        Assert.Empty(Lines.Asns("")!);
    }

    [Fact]
    public void ChildrenOption()
    {
        Assert.True(AppRules.HasChildren(" Children:name:code"));
        Assert.Equal(["children:name:code", @"children:C:\Tools"], AppRules.SetChildren(["name:code", @"children: C:\Tools"], true));
        Assert.Equal(["name:code"], AppRules.SetChildren(["children:name:code"], false));
        Assert.False(AppRules.AllHaveChildren([]));
        // A depth that was written stays.
        Assert.Equal(["children[depth=2]:name:code"], AppRules.SetChildren(["children[depth=2]: name:code"], true));
        Assert.Equal(["name:code"], AppRules.SetChildren(["Children[depth=2]:name:code"], false));
        Assert.False(AppRules.HasChildren("children[ab]"));
        var line = RulesCheck.Local("app: children[depth=2]:name:code", RulesCheck.ModeApps, null).Lines[0];
        Assert.Null(line.Error);
        Assert.Equal([(0, 4), (5, 18), (23, 5), (28, 4)], line.Parts.Select(p => (p.Start, p.Len)));
    }

    [Fact]
    public void HelperUpdateCheck()
    {
        var f = Path.GetTempFileName();
        File.WriteAllText(f, "abc");
        Assert.Equal("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", HelperUpdate.BuildOf(f));
        File.Delete(f);
        Assert.Null(HelperUpdate.BuildOf(f));
        Assert.False(HelperUpdate.Needed(null, "x"));
        Assert.True(HelperUpdate.Needed(new HelperStatus(), "x"));
        Assert.False(HelperUpdate.Needed(new HelperStatus { Build = "AB" }, "ab"));
        Assert.True(HelperUpdate.Needed(new HelperStatus { Build = "ab" }, "cd"));
    }

    [Fact]
    public async Task DemoHelperBehavesLikeTheHelper()
    {
        var d = new DemoHelper();
        var s = await d.StatusAsync();
        Assert.Equal(SnakeKit.HomeStatus.Home, s.Home!.State);
        var c = await d.ConfigAsync();
        c.Policies[0].Tunnels = ["nowhere"];
        await Assert.ThrowsAsync<HelperException>(() => d.SetConfigAsync(c));
        c = await d.ConfigAsync();
        c.ForgetRouter(c.Routers[0].Key);
        s = await d.SetConfigAsync(c);
        Assert.Equal(SnakeKit.HomeStatus.Found, s.Home!.State);
        Assert.NotEmpty(await d.RecordsAsync());
    }

    [Fact]
    public void Formatting()
    {
        Assert.Equal("512 bytes", Format.Bytes(512));
        Assert.Equal("1 second ago", Format.Ago(DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch.AddSeconds(1)));
        Assert.Equal("2 hours ago", Format.Ago(DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch.AddHours(2.5)));
    }
}
