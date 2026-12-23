namespace SnakeKit;

/// Sample answers about HTTPS interception.
public sealed partial class DemoHelper
{
    private bool askedAgain, keepsContent, cleared;
    private int authorities;

    private static Interception SampleInterception() => new()
    {
        On = true,
        Domains = ["example.com", "news.example", "!bank.example.com"],
        Rules =
        [
            new ContentRule { Name = "No ads", Sites = ["news.example/api"], Pattern = "\"ads\":true", Action = ContentRule.Replace, Replacement = "\"ads\":false" },
            new ContentRule { Name = "No tracking", Direction = ContentRule.Upload, Where = ContentRule.Url, Pattern = "/track?", Action = ContentRule.Block },
        ],
    };

    private InterceptionStatus.Info SampleInfo() => new()
    {
        Subject = "Snake CA 3F2A", Fingerprint = (authorities % 2 == 0 ? "3F:2A" : "9C:41") + ":7B:10:55:E8:0D:C4", NotAfter = new DateTimeOffset(2036, 11, 28, 10, 0, 0, TimeSpan.Zero),
    };

    public Task<InterceptionStatus> InterceptionAsync(CancellationToken ct = default) => Task.FromResult(new InterceptionStatus
    {
        On = cfg.Mitm?.On == true, Ca = SampleInfo(),
        List = askedAgain ? [] :
        [
            new() { App = new AppInfo { Path = @"C:\Program Files\Bank\Bank.exe" }, Name = "api.example.com", Reason = "the app does not accept Snake's certificate", Blocked = cfg.Mitm?.BlockRefused },
        ],
    });

    public Task<Authority> AuthorityAsync(CancellationToken ct = default) => Task.FromResult(new Authority { Info = SampleInfo() });

    public Task<Authority> NewAuthorityAsync(CancellationToken ct = default)
    {
        authorities++;
        return AuthorityAsync(ct);
    }

    public Task<InterceptionStatus> AskAgainAsync(CancellationToken ct = default)
    {
        askedAgain = true;
        return InterceptionAsync(ct);
    }

    public Task<LiveTraffic> LiveAsync(long after, CancellationToken ct = default) =>
        Task.FromResult(new LiveTraffic { Seq = 3, Content = keepsContent, Events = cleared || after == 3 ? [] : [Sample(1, false), Sample(2, false), Sample(3, false)] });

    public Task<Exchange> ExchangeAsync(long id, CancellationToken ct = default) => Task.FromResult(Sample(id, keepsContent));

    public Task<LiveTraffic> KeepContentAsync(bool on, CancellationToken ct = default)
    {
        keepsContent = on;
        return LiveAsync(3, ct);
    }

    public Task<LiveTraffic> ClearLiveAsync(CancellationToken ct = default)
    {
        cleared = true;
        return LiveAsync(3, ct);
    }

    private static Exchange Sample(long id, bool content)
    {
        var e = new Exchange { Id = id, Time = DateTimeOffset.Now, App = new AppInfo { Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, Method = "GET", Host = "example.com", Path = "/", Done = true };
        switch (id)
        {
            case 1:
                (e.Host, e.Path, e.Status, e.Received, e.Edited) = ("news.example", "/api/front?page=1", 200, 18240, true);
                e.Matches = [new() { Rule = "No ads", Count = 2 }];
                break;
            case 2:
                (e.Status, e.Received) = (200, 1256);
                break;
            default:
                (e.Method, e.Path, e.Blocked) = ("POST", "/track?id=7", ContentRule.Upload);
                e.Matches = [new() { Rule = "No tracking", Count = 1 }];
                break;
        }
        if (content) (e.RequestHeaders, e.AnswerHeaders, e.AnswerBody) = (["accept: application/json"], ["content-type: application/json"], """{"title":"Hello","ads":false}""");
        return e;
    }
}
