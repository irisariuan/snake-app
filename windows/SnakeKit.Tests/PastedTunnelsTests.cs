using Xunit;

namespace SnakeKit.Tests;

public class PastedTunnelsTests
{
    [Theory]
    [InlineData("[Interface]\nPrivateKey = x", true)]
    [InlineData("client\r  remote vpn.example.com 1194", true)]
    [InlineData("hello world", false)]
    [InlineData("https://example.com/remote x", false)]
    [InlineData("remote", false)]
    [InlineData("# remote x", false)]
    [InlineData("", false)]
    public void LooksRight(string text, bool right) => Assert.Equal(right, TunnelProfile.LooksRight(text));

    [Theory]
    [InlineData("[Interface]\r\nPrivateKey = x\r\n\r\n\n", "[Interface]\nPrivateKey = x\n")]
    [InlineData("[Interface]\rPrivateKey = x", "[Interface]\nPrivateKey = x\n")]
    [InlineData("remote \u201Cvpn.example\u201D 1194", "remote \"vpn.example\" 1194\n")]
    [InlineData("auth\u2014user\u2014pass", "auth--user--pass\n")]
    [InlineData("", "")]
    public void Tidied(string text, string tidy) => Assert.Equal(tidy, TunnelProfile.Tidied(text));

    [Fact]
    public void TheTextSaysWhichKindItIs()
    {
        var c = new ClientConfig();
        var wireguard = c.AddPasted(" Tokyo ", "[Interface]\rPrivateKey = x");
        var openvpn = c.AddPasted("Office", "client\rremote vpn.example.com 1194\r");
        Assert.Equal(("Tokyo", TunnelType.WireGuard, "[Interface]\nPrivateKey = x\n"), (wireguard.Name, wireguard.Type, wireguard.Conf));
        Assert.Equal((TunnelType.OpenVPN, "client\nremote vpn.example.com 1194\n"), (openvpn.Type, openvpn.Conf));
        Assert.Equal(2, c.Tunnels.Select(t => t.Id).Distinct().Count());
        Assert.Equal(TunnelType.OpenVPN, c.AddTunnel(@"C:\Files\office.ovpn", "client").Type);
    }
}
