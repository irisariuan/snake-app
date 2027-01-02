using Xunit;

namespace SnakeKit.Tests;

public class MitmListsTests
{
    private const string Address = "https://lists.example/ads";

    private static MitmList Followed() => new() { Name = "Ads", Source = Address, Lines = ["# by x", "ads.example", "!bank.example"] };

    private static ClientConfig Config() => new()
    {
        Policies = [new() { Id = 1, Name = "One", Mitm = ["own.example"], MitmLists = ["Ads"] }, new() { Id = 2, Name = "Two" }],
        MitmLists = [Followed(), new() { Name = "Mine", Lines = ["mine.example"] }],
    };

    private static MitmUpdate Update(string mark, params string[] lines) => new() { Mark = mark, Lines = [.. lines] };

    private static void Same<T>(T a, T b) => Assert.Equal(Json.Write(a), Json.Write(b));

    [Fact]
    public void ReadsTheHelpersAnswer()
    {
        const string json = """{"list":{"name":"X","source":"https://other.example/","lines":["x.example"]},"mark":"m","left_out":[{"line":2,"text":"?","error":"not a rule"}],"left_out_count":1}""";
        var got = Json.Read<MitmListImport>(json);
        Assert.Equal("1 line is no rule and was left out.\nLine 2: not a rule", got.Note);
        // The address is the one that was typed.
        Same(new MitmList { Name = "X", Source = "https://a.example/x", Lines = ["x.example"] }, got.ToList("file", "https://a.example/x"));
        Assert.Equal("file", new MitmListImport().ToList("file", Address).Name);
    }

    /// Also when there are none: the helper keeps what an app leaves out.
    [Fact]
    public void IsAlwaysSent()
    {
        var sent = Json.Write(new ClientConfig { Policies = [new() { Id = 1, Name = "One" }] });
        Assert.Equal(3, sent.Split("\"mitm_lists\":[]").Length);
        const string list = """{"name":"Ads","source":"https://lists.example/ads","lines":["a.example"],"waiting":{"lines":["b.example"],"mark":"2"},"skipped":"1","new":[1]}""";
        Assert.Equal(list, Json.Write(Json.Read<MitmList>(list)));
    }

    [Fact]
    public void Offers()
    {
        var l = Followed();
        l.Offer(Update("2", "ads.example", "shop.example"));
        Assert.Equal("2", l.Waiting?.Mark);
        Assert.Equal(3, l.Lines.Count);
        var changes = new MitmChanges(l.Lines, l.Waiting!.Lines);
        Assert.Equal(["shop.example"], changes.Added);
        Assert.Equal(["# by x", "!bank.example"], changes.Removed);
        Assert.Equal(1, changes.Opened);
        Assert.False(changes.Reordered);
        Assert.True(new MitmChanges(["a", "b"], ["b", "c", "a"]).Reordered);
        Assert.True(new MitmChanges(["a"], ["a", "a"]).Reordered);
        // Turned down: not again, until the address has something else.
        l.Answer(false);
        Assert.Equal((null, "2", 3), (l.Waiting, l.Skipped, l.Lines.Count));
        l.Offer(Update("2", "ads.example", "shop.example"));
        Assert.Null(l.Waiting);
        l.Offer(Update("3", "z.example"));
        Assert.Equal("3", l.Waiting?.Mark);
        // The address went back to what is in use.
        l.Offer(Update("1", [.. Followed().Lines]));
        Same(Followed(), l);
        l.Offer(Update("3", "z.example"));
        l.Answer(true);
        Assert.Equal(["z.example"], l.Lines);
        Assert.Equal((null, null), (l.Waiting, l.Skipped));
    }

    [Fact]
    public void AcceptsNewVersions()
    {
        static MitmListImport Got(string mark, string line) => new() { List = new() { Name = "Ads", Lines = [line] }, Mark = mark };
        var c = Config();
        c.Intercept(m => m.AcceptIncoming = true);
        Assert.Equal(RuleListRefresh.Changed, c.OfferMitmList("Ads", Address, Got("2", "new.example")));
        Assert.Empty(c.UpdatesWaiting());
        Assert.Equal(["new.example"], c.MitmLists[0].Lines);
        Assert.Equal(RuleListRefresh.Same, c.OfferMitmList("Ads", Address, Got("2", "new.example")));
        // Not one that was turned down, nor while one waits from before.
        c.MitmLists[0].Skipped = "3";
        Assert.Equal(RuleListRefresh.Same, c.OfferMitmList("Ads", Address, Got("3", "no.example")));
        // Also once it comes back.
        Assert.Equal(RuleListRefresh.Same, c.OfferMitmList("Ads", Address, Got("2", "new.example")));
        Assert.Equal(RuleListRefresh.Same, c.OfferMitmList("Ads", Address, Got("3", "no.example")));
        c.MitmLists[0].Offer(new MitmUpdate { Lines = ["waits.example"], Mark = "4" });
        Assert.Equal(RuleListRefresh.Changed, c.OfferMitmList("Ads", Address, Got("5", "later.example")));
        Assert.Equal("5", c.MitmLists[0].Waiting?.Mark);
        Assert.Equal(["new.example"], c.MitmLists[0].Lines);
    }

    [Fact]
    public void AnswersOnlyWhatWasShown()
    {
        var c = Config();
        var got = new MitmListImport { List = new() { Name = "Other Name", Lines = ["new.example"] }, Mark = "2" };
        Assert.Equal(RuleListRefresh.Changed, c.OfferMitmList("Ads", Address, got));
        Assert.Equal(["Ads"], c.UpdatesWaiting());
        Assert.Equal(RuleListRefresh.Same, c.OfferMitmList("Ads", Address, got));
        Assert.Equal(RuleListRefresh.OtherList, c.OfferMitmList("Ads", "https://else.example/", got));
        Assert.False(c.AnswerMitmList("Ads", "1", true));
        Assert.Equal(3, c.MitmLists[0].Lines.Count);
        Assert.True(c.AnswerMitmList("Ads", "2", true));
        Assert.Equal(["new.example"], c.MitmLists[0].Lines);
    }

    [Fact]
    public void SavesAndRemoves()
    {
        var c = Config();
        Assert.False(c.RemoveMitmList("Ads"));
        c.MitmLists[0].Offer(Update("2", "new.example"));
        // A new name, the policies follow, and what waits goes on waiting.
        var l = Followed();
        l.Name = " Pages ";
        Assert.Null(c.SaveMitmList(l, "Ads"));
        Assert.Equal(["Pages"], c.Policies[0].MitmLists);
        Assert.Equal("2", c.MitmLists[0].Waiting?.Mark);
        // The person typed just what waits.
        var typed = c.Copy();
        Assert.Null(typed.SaveMitmList(new() { Name = "Pages", Source = Address, Lines = ["new.example"] }, "Pages"));
        Assert.Null(typed.MitmLists[0].Waiting);
        // Another address: what the earlier one had is no word about it.
        typed = c.Copy();
        Assert.Null(typed.SaveMitmList(new() { Name = "Pages", Source = "https://b.example/" }, "Pages"));
        Assert.Null(typed.MitmLists[0].Waiting);
        var was = Json.Write(c);
        Assert.NotNull(c.SaveMitmList(new() { Name = "Pages", Source = "http://b.example/" }, "Pages"));
        Assert.NotNull(c.SaveMitmList(new() { Name = "Mine" }, "Pages"));
        Assert.NotNull(c.SaveMitmList(new() { Name = " " }, null));
        Assert.Equal(was, Json.Write(c));
        Assert.True(c.RemoveMitmList("Mine"));
        Assert.Equal(["Pages"], c.MitmLists.Select(x => x.Name));
    }

    [Fact]
    public void PoliciesWait()
    {
        var c = Config();
        (c.Policies[1].MitmLists, c.Policies[1].MitmHeld) = (["Mine"], true);
        Assert.Equal(["Two"], c.PoliciesWaiting().Select(p => p.Name));
        // The person's own, also of a policy a router gives.
        var opened = c.Policies[0].Copy();
        var own = opened.Copy();
        own.MitmLists = [];
        Assert.True(own.SameOnRouter(opened));
        Assert.False(own.SameSites(opened));
        c.SaveOwn(own, opened, [], []);
        Assert.Empty(c.Policies[0].MitmLists);
        c.PutFollowed(opened);
        Assert.Empty(c.Policies[0].MitmLists);
    }

    [Fact]
    public void LooksOnceADay()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        var lists = Config().MitmLists;
        var t = new MitmListTimes();
        int Due(double hours) => t.Due(lists, now.AddHours(hours)).Count;
        Assert.Equal(["Ads"], t.Due(lists, now).Select(l => l.Name));
        t.Looked(Address, true, now);
        // The clock was wrong when it is further away than a day.
        Assert.Equal((0, 1, 1), (Due(23), Due(25), Due(-1)));
        t = Json.Read<MitmListTimes>(Json.Write(t));
        Assert.Equal(0, Due(23));
        lists[0].Name = "Other";
        Assert.Equal(0, Due(1));
        // Not reached: sooner, but each time later, and never after a day.
        t.Looked(Address, false, now);
        Assert.Equal((0, 1), (Due(0.5), Due(1)));
        t.Looked(Address, false, now);
        Assert.Equal((0, 1), (Due(1), Due(2)));
        for (var i = 0; i < 70; i++) t.Looked(Address, false, now);
        Assert.Equal((0, 1), (Due(23), Due(24)));
        t.Keep([]);
        Assert.Empty(t.Looks);
    }
}
