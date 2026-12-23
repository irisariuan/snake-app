namespace SnakeKit;

/// The DNS server of a policy, a folder or the global settings as an editor
/// shows it (snake-core config.Leak: a server asked encrypted needs the name
/// on its certificate). The same as mac/Sources/SnakeKit/EncryptedLookups.swift.
/// Over is Tls, Https or "" (not encrypted); Name and Path are empty for the
/// usual ones.
public sealed record DnsChoice(string Server = "", string Over = "", string Name = "", string Path = "")
{
    public const string Tls = "dot", Https = "doh";

    public static DnsChoice Of(Leak l) => new(l.DnsServer ?? "", l.DnsProtocol is Tls or Https ? l.DnsProtocol : "", l.DnsTlsName ?? "", l.DnsDohPath ?? "");

    /// Certificate names of well-known servers (snake-core
    /// config.resolverNames): nobody needs to type these.
    private static readonly Dictionary<string, string> Names = new()
    {
        ["9.9.9.9"] = "dns.quad9.net", ["149.112.112.112"] = "dns.quad9.net", ["9.9.9.11"] = "dns11.quad9.net",
        ["1.1.1.1"] = "cloudflare-dns.com", ["1.0.0.1"] = "cloudflare-dns.com",
        ["8.8.8.8"] = "dns.google", ["8.8.4.4"] = "dns.google",
        ["94.140.14.14"] = "dns.adguard-dns.com", ["94.140.15.15"] = "dns.adguard-dns.com",
        ["208.67.222.222"] = "dns.opendns.com", ["208.67.220.220"] = "dns.opendns.com",
        ["194.242.2.2"] = "dns.mullvad.net",
    };

    public string? UsualName => Names.GetValueOrDefault(Server);

    /// Whether a server of one's own is named, which can be asked encrypted.
    public bool HasServer => Server.Length > 0 && Server != Words.DnsAnnounced;

    /// Encrypted is chosen, but its name is not there.
    public bool Incomplete => HasServer && Over.Length > 0 && Name.Length == 0 && UsualName is null;

    /// Writes it into l. Not for one that is Incomplete.
    public void PutInto(Leak l)
    {
        l.DnsServer = Server.Length > 0 ? Server : null;
        var whole = HasServer && Over.Length > 0;
        l.DnsProtocol = whole ? Over : null;
        l.DnsTlsName = whole && Name.Length > 0 ? Name : null;
        l.DnsDohPath = whole && Over == Https && Path.Length > 0 ? Path : null;
    }

    /// "9.9.9.9 over TLS".
    public string Text => !HasServer ? Tr.T("the tunnel's own server") : Over switch
    {
        Tls => Tr.F($"{Server} over TLS"),
        Https => Tr.F($"{Server} over HTTPS"),
        _ => Server,
    };
}
