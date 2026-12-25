using SnakeKit;
using Xunit;

public class DnsListsTests
{
    /// None and empty are different things, and both survive a save, as does
    /// what this app does not know.
    [Fact]
    public void Settings()
    {
        var c = Json.Read<ClientConfig>("""{"version":1,"dns_lists":{"doh_addresses":[],"canary_domains":["a.test"],"later":7}}""").Copy();
        Assert.Null(c.DnsLists!.Names);
        Assert.Empty(c.DnsLists.Addresses!);
        Assert.Equal(["a.test"], c.DnsLists.Canary!);
        Assert.Contains("\"dns_lists\":{\"doh_addresses\":[],\"canary_domains\":[\"a.test\"],\"later\":7}", Json.Write(c));
        Assert.DoesNotContain("dns_lists", Json.Write(new ClientConfig()));
    }

    [Fact]
    public void Draft()
    {
        var preset = new DnsLists { Names = ["# Google", "dns.google"], Addresses = ["8.8.8.8"], Canary = ["use-application-dns.net"] };
        var c = new ClientConfig { DnsLists = new() { Addresses = [] } };
        var d = new DnsListsDraft(c.DnsLists, preset);
        Assert.True(d.IsPreset(DnsLists.Kind.Names));
        Assert.False(d.IsPreset(DnsLists.Kind.Addresses));
        Assert.Equal(1, d.Count(DnsLists.Kind.Names));
        Assert.True(d.Changed().IsEmpty);

        // As the box gives it back, unchanged and changed.
        d[DnsLists.Kind.Names] = "# Google\rdns.google";
        Assert.True(d.Changed().IsEmpty);
        d[DnsLists.Kind.Names] = "dns.google\r\v my.dns.test\v";
        d[DnsLists.Kind.Addresses] = d.Preset(DnsLists.Kind.Addresses);
        var changed = d.Changed();
        Assert.Equal(["dns.google", "my.dns.test"], changed.Names!);
        Assert.Equal(["8.8.8.8"], changed.Addresses!);
        Assert.Null(changed.Canary);

        // The helper leaves out what is the built-in list. A list changed
        // elsewhere meanwhile stays.
        c.DnsLists!.Canary = ["b.test"];
        DnsLists.Put(new() { Names = changed.Names }, changed, c);
        Assert.Equal(["dns.google", "my.dns.test"], c.DnsLists.Names!);
        Assert.Null(c.DnsLists.Addresses);
        Assert.Equal(["b.test"], c.DnsLists.Canary!);
        var only = new ClientConfig { DnsLists = new() { Addresses = [] } };
        DnsLists.Put(new(), new() { Addresses = ["8.8.8.8"] }, only);
        Assert.Null(only.DnsLists);
        Assert.Empty(new DnsLists { Canary = ["# a.test"] }.OwnCanary!);
        Assert.Null(new DnsLists().OwnCanary);
    }
}
