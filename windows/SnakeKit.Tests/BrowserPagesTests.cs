using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class BrowserPagesTests
{
    [Fact]
    public void AServerSaysHowItGoesAndWhyItFailed()
    {
        var page = Json.Read<BrowserPage>("""
            {"id":3,"page":"news.example","app":{"path":"C:\\x\\firefox.exe"},"time":"2026-12-27T09:00:00Z","servers":3,"failed":2,"asked":[
            {"name":"a.example","count":2,"error":"net::ERR_CONNECTION_RESET","state":"direct","text":"Not tunnelled"},
            {"name":"b.example","count":1,"error":"net::ERR_CONNECTION_REFUSED","state":"block","text":"Blocked","policy_id":2,"policy":"Ads"},
            {"name":"203.0.113.7","count":1,"error":"NS_ERROR_NET_RESET","why":"no tunnel is up","state":"direct","text":"Not tunnelled"}]}
            """)!;
        Assert.Equal("firefox.exe \u00b7 3 servers \u00b7 2 failed", page.Detail);
        Assert.Equal(["The browser says: net::ERR_CONNECTION_RESET", "Snake blocked it.", "no tunnel is up"], page.Asked.Select(s => s.Problem));
        Assert.Equal("Blocked \u00b7 Ads", page.Asked[1].Way);
        Assert.Equal(["a.example"], page.Asked[0].Record().Rules().Select(r => r.Text));
        Assert.Equal(["cidr:203.0.113.7/32"], page.Asked[2].Record().Rules().Select(r => r.Text));
        Assert.True(page.Asked[1].Record().CanChangePolicies());
        // Refused for all apps: no policy can change that.
        Assert.False(new BrowserServer { Name = "c.example", State = "block" }.Record().CanChangePolicies());
    }

    [Fact]
    public void ARequestOfTheBrowserHasNoSize()
    {
        var e = Json.Read<Exchange>("""{"id":4503599627370497,"time":"2026-12-27T09:00:00Z","app":{},"host":"cdn.example","method":"GET","path":"/a","status":200,"sent":0,"received":0,"done":true,"browser":{"page":"news.example","kind":"script"}}""")!;
        Assert.Equal("200 \u00b7 for news.example", e.Detail);
        Assert.Single(e.Missing);
    }
}
