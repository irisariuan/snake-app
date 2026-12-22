using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class EncryptedLookupsTests
{
    private const string Asked = """{"block_quic":true,"dns_doh_path":"/q","dns_protocol":"doh","dns_server":"10.0.0.53","dns_tls_name":"dns.home.example"}""";

    private static string Sorted(Leak l) => Json.Write(new SortedDictionary<string, object?>(Json.Read<Dictionary<string, object?>>(Json.Write(l)), StringComparer.Ordinal));

    [Fact]
    public void AWholeChoiceIsWritten()
    {
        var l = Json.Read<Leak>(Asked);
        DnsChoice.Of(l).PutInto(l);
        Assert.Equal(Asked, Sorted(l));
        var c = new DnsChoice("9.9.9.9", DnsChoice.Tls);
        Assert.False(c.Incomplete);
        Assert.Equal("9.9.9.9 over TLS", c.Text);
        c.PutInto(l);
        Assert.Equal("""{"block_quic":true,"dns_protocol":"dot","dns_server":"9.9.9.9"}""", Sorted(l));
        // Nothing is said of the tunnel's own.
        new DnsChoice(Words.DnsAnnounced, DnsChoice.Tls, "x").PutInto(l);
        Assert.Equal("""{"block_quic":true,"dns_server":"announced"}""", Sorted(l));
        Assert.True(new DnsChoice("10.0.0.54", DnsChoice.Tls).Incomplete);
        Assert.False(new DnsChoice("10.0.0.54", DnsChoice.Tls, "dns.example.org").Incomplete);
        Assert.False(new DnsChoice("10.0.0.54").Incomplete);
    }

    [Fact]
    public void HowAServerIsAskedIsInheritedWithIt()
    {
        var asked = Json.Read<Leak>(Asked);
        Assert.Equal("doh", new Leak().Over(asked).DnsProtocol);
        var l = new Leak { DnsServer = "1.1.1.1" }.Over(asked);
        Assert.Equal(("1.1.1.1", null, null, null), (l.DnsServer, l.DnsProtocol, l.DnsTlsName, l.DnsDohPath));
    }
}
