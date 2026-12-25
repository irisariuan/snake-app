using System.Text.Json;
using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

/// "Add … to a policy" on the Activity page; the same cases in every app.
public class RuleUseTests
{
    static readonly RecordRule Site = new("github.com", new Rule(RuleKind.Site, "github.com"));
    static readonly RecordRule Api = new("api.github.com", new Rule(RuleKind.Site, "api.github.com"));
    static readonly RecordRule App = new("news.exe", new Rule(RuleKind.Program, @"C:\News\news.exe"));
    static readonly RecordRule Address = new("203.0.113.9", new Rule(RuleKind.Range, "203.0.113.9/32"));
    const string Mail = @"C:\Mail\mail.exe";

    static Policy P(int id, params string[] domains) => new() { Id = id, Name = "P" + id, Enabled = true, Domains = [.. domains] };
    static ClientConfig Of(params Policy[] policies) => new() { Policies = [.. policies] };
    static List<int?> Offered(ClientConfig c, RecordRule rule, int? taker = null, int? profile = null, params RecordRule[] all) =>
        c.UsesOf(rule, [.. all], taker, profile).Select(u => u.PolicyId).ToList();
    static List<int> Ids(ClientConfig c) => c.Policies.Select(p => p.Id).ToList();

    [Fact]
    public void OnlyPoliciesThatTakeMore()
    {
        var c = Of(P(1, "example.org"), P(2), P(3, "example.org"), P(4, "!example.org", "drop:ads.example"), P(5, "example.org"), P(6, "example.org"), P(7), P(8));
        c.Policies[1].Apps = [Mail];
        c.Policies[2].Apps = [Mail];
        c.Policies[4].AllTraffic = true;
        c.Policies[5].Enabled = false;
        c.Policies[6].Apps = ["[route=false]:" + Mail];
        c.Policies[7].ExcludeApps = [Mail];
        Assert.Equal([1], Offered(c, Site));
        Assert.Equal([1], Offered(c, Address));
        Assert.Equal([2], Offered(c, App));
    }

    [Fact]
    public void OnlyBeforeTheOneThatTakesIt()
    {
        var c = Of(P(1, "example.org"), P(2, "example.org"), P(3, "example.org"));
        Assert.Equal([1], Offered(c, Site, taker: 2));
        Assert.Empty(Offered(c, Site, taker: 1));
        // A rule added a moment ago decides, not the policy in the record.
        c.Policies[1].Domains.Add("github.com");
        Assert.Equal([1], Offered(c, Api, taker: 3));
        Assert.Equal(2, c.NewUseOf(Site, [], 3, null).Before);
    }

    [Fact]
    public void ByTheProfileThatRuns()
    {
        var c = Of(P(1, "example.org"), P(2, "example.org"));
        c.Profiles = [new Profile { Id = 9, Name = "Work", Policies = [2] }];
        Assert.Equal([2], Offered(c, Site, profile: 9));
    }

    [Theory]
    [InlineData("!github.com", false, true)]
    [InlineData("!*.com", false, false)]
    [InlineData("!hub.com", true, true)]
    [InlineData("!203.0.113.9", true, false)]
    [InlineData("!cidr:203.0.113.9/32", true, false)]
    [InlineData("!ip:203.0.113.9", true, false)]
    [InlineData("!203.0.113.0/24", true, false)]
    [InlineData("!198.51.100.0/24", true, true)]
    public void AnExceptionWins(string exception, bool site, bool address)
    {
        var c = Of(P(1, "example.org", exception));
        Assert.Equal(site, Offered(c, Api).Count > 0);
        Assert.Equal(address, Offered(c, Address).Count > 0);
        // One for the other part of the same connection counts too.
        Assert.Equal(site && address, Offered(c, Address, null, null, Api, Address).Count > 0);
    }

    [Fact]
    public void AListsExceptionsCount()
    {
        var c = Of(P(1));
        c.Policies[0].Lists = ["L"];
        c.RuleLists = [new RuleList { Name = "L", Domains = ["example.org", "!github.com"] }];
        Assert.Empty(Offered(c, Site));
        Assert.Equal([1], Offered(c, Address));
    }

    [Fact]
    public void ANewPolicyIsAskedFirst()
    {
        var c = Of(P(1), P(2), P(3));
        c.PutBefore(3, c.NewUseOf(Site, [], 2, null).Before);
        Assert.Equal([1, 3, 2], Ids(c));
        c.PutBefore(3, null);
        Assert.Equal([1, 3, 2], Ids(c));

        ClientConfig Nested(string? folder)
        {
            var n = Of(P(1), P(2), P(3), P(4));
            n.Policies[1].Folder = n.Policies[2].Folder = "Inner";
            n.Policies[3].Folder = folder;
            n.Folders = [new Folder { Name = "Work" }, new Folder { Name = "Inner", Parent = "Work" }, new Folder { Name = "Else" }];
            n.PutBefore(4, 3);
            return n;
        }
        Assert.Equal([1, 4, 2, 3], Ids(Nested(null)));
        Assert.Equal([1, 4, 2, 3], Ids(Nested("Work")));
        Assert.Equal([1, 2, 4, 3], Ids(Nested("Inner")));
        Assert.Equal([1, 2, 3, 4], Ids(Nested("Else")));
    }

    [Theory]
    [InlineData("203.0.112.0/23", "203.0.113.9/32", true)]
    [InlineData("203.0.112.0/24", "203.0.113.9/32", false)]
    [InlineData("203.0.113.9/32", "203.0.113.0/24", false)]
    [InlineData("2001:db8::/33", "2001:db8::1", true)]
    [InlineData("::/0", "203.0.113.9", false)]
    [InlineData("0.0.0.0/0", "203.0.113.9", true)]
    public void Ranges(string outer, string inner, bool holds) => Assert.Equal(holds, RuleUses.RangeHolds(outer, inner));

    [Fact]
    public void RulesOfAConnection()
    {
        static FlowRecord Read(string json) => JsonSerializer.Deserialize<FlowRecord>(json)!;
        static string[] Texts(FlowRecord r) => [.. r.Rules().Select(x => x.Text)];
        var r = Read("""{"dst":"203.0.113.9:443","name":"example.org","app":{"path":"C:\\Tools\\a.exe"},"verdict":{"matched":true,"policy":2}}""");
        Assert.Equal([@"app:C:\Tools\a.exe", "example.org", "cidr:203.0.113.9/32"], Texts(r));
        Assert.True(r.CanChangePolicies());
        Assert.Equal(["app:/Applications/News.app", "cidr:2001:db8::1/128"], Texts(Read("""{"dst":"[2001:db8::1]:443","name":"printer","app":{"path":"/Applications/News.app/Contents/MacOS/News"}}""")));
        var lookup = Read("""{"dst":"198.18.0.2:53","name":"example.org","lookup":true,"verdict":{"matched":true,"policy":2}}""");
        Assert.Equal(["example.org"], Texts(lookup));
        Assert.False(lookup.CanChangePolicies());
        Assert.False(Read("""{"dst":"203.0.113.9:443","verdict":{"matched":true}}""").CanChangePolicies());
    }
}
