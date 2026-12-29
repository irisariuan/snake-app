using SnakeKit;
using Xunit;

public class RevisionsTests
{
    [Fact]
    public void OwnSavesAreFollowed()
    {
        var r = new Revisions();
        Assert.Null(r.Newest(null));
        Assert.Equal("1", r.Newest("1"));
        r.Saved("1", "2");
        r.Saved("2", "3");
        r.Saved("3", null);
        r.Saved(null, "9");
        Assert.Equal(("3", "3", "9"), (r.Newest("1"), r.Newest("2"), r.Newest("9")));
        // One that comes back does not lead round in circles.
        r.Saved("3", "1");
        Assert.Equal("1", r.Newest("2"));
    }

    /// The helper tidies what it saves: that is the same save.
    [Fact]
    public void ATidiedSaveIsRecognised()
    {
        var sent = Json.Read<ClientConfig>("""
            {"revision":"a-1","policies":[{"id":1,"name":"P","enabled":true,"leak":{},"later":1}],"profiles":[{"id":1,"name":"Work ","policies":[2,1],"routers":["gone"]}],
             "global":{"tunnels":["gone"]},"other_dns":"gone","profile_pick":7}
            """);
        var has = Json.Read<ClientConfig>("""
            {"revision":"a-2","version":1,"mode":"isolated","tunnels":null,"profiles":[{"policies":[1],"id":1,"name":"Work"}],
             "policies":[{"id":1,"name":"P","enabled":true,"later":1}],"profile_switches":true}
            """);
        Assert.True(has.Holds(sent));
        // Off is not the same as not set.
        sent.Policies[0].KillSwitch = false;
        Assert.False(has.Holds(sent));
    }

    /// What this app does not know goes back as it came.
    [Fact]
    public void UnknownSettingsAreKept()
    {
        var c = Json.Read<ClientConfig>("""{"later":{"a":0},"policies":[{"id":1,"name":"P","shield":false,"leak":{"new":""}}]}""").Copy();
        var text = Json.Write(c);
        foreach (var part in new[] { "\"later\":{\"a\":0}", "\"shield\":false", "\"new\":\"\"" }) Assert.Contains(part, text);
    }

    /// The sample helper refuses as the real one does.
    [Fact]
    public async Task TheSampleHelperNamesRevisions()
    {
        var h = new DemoHelper();
        var c = await h.ConfigAsync();
        Assert.Equal(c.Revision, (await h.StatusAsync()).ConfigRevision);
        var s = await h.SetConfigAsync(c);
        Assert.NotEqual(c.Revision, s.Revision);
        await Assert.ThrowsAsync<HelperException>(() => h.SetConfigAsync(c));
    }
}
