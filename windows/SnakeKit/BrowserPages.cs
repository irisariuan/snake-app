using System.Net;
using System.Text.Json.Serialization;

namespace SnakeKit;

// What pages load, as Snake's browser extension tells it once the person has
// switched that on in the extension (snake-core daemon/browserpages.go).

public sealed class BrowserPages
{
    /// The page that loaded last first.
    [JsonPropertyName("pages")] public List<BrowserPage> Pages { get; set => field = value ?? []; } = [];
    /// An extension sends full requests while live traffic is on.
    [JsonPropertyName("full")] public bool Full { get; set; }
}

public sealed class BrowserPage
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("page")] public string Page { get; set; } = "";
    [JsonPropertyName("app")] public AppInfo App { get; set => field = value ?? new(); } = new();
    /// When it last loaded something.
    [JsonPropertyName("time")] public DateTimeOffset Time { get; set; }
    [JsonPropertyName("servers")] public int Servers { get; set; }
    /// How many of them did not answer.
    [JsonPropertyName("failed")] public int Failed { get; set; }
    /// The servers; a list leaves them out.
    [JsonPropertyName("asked")] public List<BrowserServer> Asked { get; set => field = value ?? []; } = [];

    /// "firefox.exe · 12 servers · 1 failed"
    [JsonIgnore]
    public string Detail
    {
        get
        {
            List<string> parts = App.DisplayName.Length > 0 ? [App.DisplayName] : [];
            parts.Add(Servers == 1 ? Tr.T("1 server") : Tr.F($"{Servers} servers"));
            if (Failed > 0) parts.Add(Tr.F($"{Failed} failed"));
            return string.Join(" \u00b7 ", parts);
        }
    }
}

/// A server that a page asked, and how the browser's connections to it go now.
public sealed class BrowserServer
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("count")] public int Count { get; set; }
    /// The browser's word for what went wrong with the last request.
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// One of PolicyWay's states, and its phrase.
    [JsonPropertyName("state")] public string State { get; set; } = "";
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("policy_id")] public int? PolicyId { get; set; }
    [JsonPropertyName("policy")] public string? Policy { get; set; }
    [JsonPropertyName("rule")] public string? Rule { get; set; }
    /// Snake's own reason for the error, if the way there failed.
    [JsonPropertyName("why")] public string? Why { get; set; }

    /// "Blocked · Work", "Not tunnelled".
    [JsonIgnore] public string Way => (Text.Length == 0 ? Tr.T("Paused") : Tr.Said(Text)) + (string.IsNullOrEmpty(Policy) ? "" : " \u00b7 " + Policy);

    /// Why it failed, Snake's own reason first. null: it did not.
    [JsonIgnore]
    public string? Problem => string.IsNullOrEmpty(Error) ? null
        : State == "block" ? Tr.T("Snake blocked it.")
        : !string.IsNullOrEmpty(Why) ? Tr.Said(Why).ControlsShown()
        : Tr.F($"The browser says: {Error.ControlsShown()}");

    /// The same as a connection, for "Add … to…": only its site or address.
    public FlowRecord Record()
    {
        var address = IPAddress.TryParse(Name, out var at);
        return new()
        {
            Network = "tcp", Dst = address ? new IPEndPoint(at!, 443).ToString() : "", Name = address ? null : Name,
            Verdict = new() { Action = State, Policy = PolicyId, PolicyName = Policy, Rule = Rule, Matched = PolicyId is not null || State == "block" },
        };
    }
}

/// What only the browser knows of a request that its extension told of.
public sealed class ToldByBrowser
{
    /// The site of the page that asked.
    [JsonPropertyName("page")] public string? Page { get; set; }
    /// "script", "image"…, in the browser's words.
    [JsonPropertyName("kind")] public string? Kind { get; set; }
}

public partial interface IHelperApi
{
    Task<BrowserPages> BrowserPagesAsync(CancellationToken ct = default);
    Task<BrowserPage> BrowserPageAsync(long id, CancellationToken ct = default);
    Task<BrowserPages> ClearBrowserPagesAsync(CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<BrowserPages> BrowserPagesAsync(CancellationToken ct = default) => Call<BrowserPages>(HttpMethod.Get, "/v1/browser/pages", null, 15, ct);
    public Task<BrowserPage> BrowserPageAsync(long id, CancellationToken ct = default) => Call<BrowserPage>(HttpMethod.Get, $"/v1/browser/pages/{id}", null, 15, ct);
    public Task<BrowserPages> ClearBrowserPagesAsync(CancellationToken ct = default) => Call<BrowserPages>(HttpMethod.Delete, "/v1/browser/pages", null, 15, ct);
}
