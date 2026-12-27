namespace SnakeKit;

public sealed partial class DemoHelper
{
    private bool pagesCleared;

    private static BrowserPage SamplePage(long id) => id == 1
        ? new()
        {
            Id = 1, Page = "news.example", App = new() { Path = @"C:\Program Files\Mozilla Firefox\firefox.exe" }, Time = DateTimeOffset.UnixEpoch, Servers = 4, Failed = 2,
            Asked =
            [
                new() { Name = "news.example", Count = 3, State = "direct", Text = "Not tunnelled" },
                new() { Name = "video.example.net", Count = 2, Error = "net::ERR_CONNECTION_RESET", State = "tunnel", Text = "Connected to tunnel \u201cHome WG\u201d", PolicyId = 1, Policy = "Work", Rule = "example.net" },
                new() { Name = "ads.example", Count = 4, Error = "net::ERR_CONNECTION_REFUSED", State = "block", Text = "Blocked", PolicyId = 2, Policy = "Ads", Rule = "ads.example" },
                new() { Name = "pictures.example.org", Count = 18, State = "direct", Text = "Not tunnelled" },
            ],
        }
        : new() { Id = id, Page = "www.example.com", App = new() { Path = @"C:\Program Files\Mozilla Firefox\firefox.exe" }, Time = DateTimeOffset.UnixEpoch, Servers = 1,
            Asked = [new() { Name = "www.example.com", Count = 1, State = "direct", Text = "Not tunnelled" }] };

    public Task<BrowserPages> BrowserPagesAsync(CancellationToken ct = default) => Task.FromResult(new BrowserPages { Pages = pagesCleared ? [] : [SamplePage(1), SamplePage(2)] });
    public Task<BrowserPage> BrowserPageAsync(long id, CancellationToken ct = default) => Task.FromResult(SamplePage(id));
    public Task<BrowserPages> ClearBrowserPagesAsync(CancellationToken ct = default)
    {
        pagesCleared = true;
        return BrowserPagesAsync(ct);
    }
}
