using System.IO.Pipes;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace SnakeKit;

/// What the app needs from the helper.
public partial interface IHelperApi
{
    Task<HelperStatus> StatusAsync(CancellationToken ct = default);
    Task<ClientConfig> ConfigAsync(CancellationToken ct = default);
    /// Settings with a revision are refused when the helper's changed since.
    Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default);
    Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default);
    Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default);
    Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default);
    /// Starts and stops routing; the helper itself keeps running.
    Task<HelperStatus> StartAsync(CancellationToken ct = default);
    Task<HelperStatus> StopAsync(CancellationToken ct = default);
    /// Pauses routing for some minutes (0: until resumed): everything goes
    /// out directly, kill switches too, while tunnels stay connected.
    Task<HelperStatus> PauseAsync(int minutes, CancellationToken ct = default);
    Task<HelperStatus> ResumeAsync(CancellationToken ct = default);
    /// Closes a tunnel's connection and opens it again.
    Task<HelperStatus> RestartTunnelAsync(string id, CancellationToken ct = default);
    /// Asks through a tunnel whether it answers and where it comes out.
    Task<TunnelHealth> CheckTunnelAsync(string id, CancellationToken ct = default);
    /// The servers connections pass (query: NetworkPath.OfPolicy, OfExit or OfTunnel).
    Task<NetworkPath> PathAsync(string query, CancellationToken ct = default);
    /// What the helper reported after a line of its log (0: all it has).
    Task<List<LogLine>> LogsAsync(long after, CancellationToken ct = default);
    /// Asks DNS one question.
    Task<LookupAnswer> LookupAsync(LookupQuestion question, CancellationToken ct = default);
    /// Reads a rule list's file, in one of the common formats. Nothing is saved.
    Task<RuleListImport> ReadListAsync(string text, CancellationToken ct = default);
    /// A list as the text of a .rules file.
    Task<string> ListTextAsync(RuleList list, CancellationToken ct = default);
    /// Ends the helper so Windows starts it again (the service's recovery
    /// action): the app's Restart. Routing is down until it is back.
    Task RestartHelperAsync(CancellationToken ct = default);
    /// Colours, problems and suggestions for rule text (mode "", "apps" or
    /// "sites"; cursor: UTF-16 offset for suggestions, null for none).
    Task<RulesCheck> CheckRulesAsync(string text, string mode, string? apps, int? cursor, CancellationToken ct = default);
    /// Makes this device's key and a tunnel profile from a snakey server's invite. Nothing is saved.
    Task<SnakeyImport> SnakeyImportAsync(string invite, string deviceName, CancellationToken ct = default);
    /// Snakey servers on this network that wait for a device to pair.
    Task<List<PairServer>> PairNearbyAsync(CancellationToken ct = default);
    /// Connects to a waiting server (address or "snakey-pair:" line) and
    /// says whether to enter its icons or to compare them.
    Task<PairJoin> PairJoinAsync(string where, string deviceName, CancellationToken ct = default);
    /// The person's answer. When it is right the result holds the tunnel
    /// to add; nothing is saved.
    Task<PairResult> PairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default);
    /// The policies the saved router of this network lets this computer
    /// copy, or how many icons it asks for first (RouterCopies.Enter).
    /// icons: the ones its page shows, once the person has entered them.
    Task<RouterCopies> CopiesAsync(IReadOnlyList<int>? icons = null, CancellationToken ct = default);
    /// Those of them, by name, as policies of this device (rules only). Nothing is saved.
    Task<List<Policy>> CopyAsync(List<string> names, string? id = null, CancellationToken ct = default);
    /// This computer as a server for other devices (Server.cs).
    Task<ServerView> ServerAsync(CancellationToken ct = default);
    /// Saves and applies the server's setup. A refusal can come after
    /// the save, when a part cannot start with it.
    Task<ServerView> SetServerAsync(ServerConfig config, string? revision, CancellationToken ct = default);
    /// Waits for one device to pair by icons, and how that goes.
    Task<ServerPairing> ServerPairStartAsync(CancellationToken ct = default);
    Task<ServerPairing> ServerPairStatusAsync(CancellationToken ct = default);
    /// The person's answer to the icons of an older device.
    Task<ServerPairing> ServerPairAnswerAsync(string id, bool match, CancellationToken ct = default);
    Task ServerPairCancelAsync(string id, CancellationToken ct = default);
    /// Adds a client of the OpenVPN or the WireGuard server (host: what its app dials). The answer holds
    /// the only copy of its profile.
    Task<VpnProfile> AddVpnClientAsync(ServerVpn vpn, string name, string host, CancellationToken ct = default);
    Task<ServerView> RemoveVpnClientAsync(ServerVpn vpn, string name, CancellationToken ct = default);
}

public sealed class SnakeyImport
{
    [System.Text.Json.Serialization.JsonPropertyName("conf")] public string Conf { get; set; } = "";
    /// What the server's owner must be told so the server lets this device in.
    [System.Text.Json.Serialization.JsonPropertyName("pin")] public string Pin { get; set; } = "";
    /// This device's Mamba public key, when the server offers Mamba (null:
    /// no Mamba, or an older helper). The device code holds both.
    [System.Text.Json.Serialization.JsonPropertyName("mamba_key")] public string? MambaKey { get; set; }
}

public sealed class CopyPolicy
{
    [System.Text.Json.Serialization.JsonPropertyName("name")] public string Name { get; set; } = "";
    [System.Text.Json.Serialization.JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [System.Text.Json.Serialization.JsonPropertyName("tunnels")] public List<string> Tunnels { get; set => field = value ?? []; } = [];
    [System.Text.Json.Serialization.JsonPropertyName("domains")] public List<string> Domains { get; set => field = value ?? []; } = [];
    [System.Text.Json.Serialization.JsonPropertyName("asns")] public List<long> Asns { get; set => field = value ?? []; } = [];
    [System.Text.Json.Serialization.JsonPropertyName("cidrs")] public List<string> Cidrs { get; set => field = value ?? []; } = [];
}

public sealed class RouterCopies
{
    [System.Text.Json.Serialization.JsonPropertyName("router")] public string Router { get; set; } = "";
    [System.Text.Json.Serialization.JsonPropertyName("key")] public string Key { get; set; } = "";
    [System.Text.Json.Serialization.JsonPropertyName("policies")] public List<CopyPolicy> Policies { get; set => field = value ?? []; } = [];
    /// The router asks for this many icons before it gives its policies.
    [System.Text.Json.Serialization.JsonPropertyName("enter")] public int Enter { get; set; }
    /// What was wrong with the icons just entered.
    [System.Text.Json.Serialization.JsonPropertyName("problem")] public string? Problem { get; set; }
    /// Names policies got with icons: the router gives them once.
    [System.Text.Json.Serialization.JsonPropertyName("id")] public string? Id { get; set; }
}

internal sealed class CopiedPolicies
{
    [System.Text.Json.Serialization.JsonPropertyName("policies")] public List<Policy> Policies { get; set => field = value ?? []; } = [];
}

/// The helper is not there, or it said no.
public sealed class HelperException(string message, bool notRunning = false, bool older = false, bool silent = false) : Exception(message)
{
    /// True when nothing answers on the helper's pipe: it is not
    /// installed, or not running.
    public bool NotRunning { get; } = notRunning;

    /// True when the helper does not know the call: a 404 without words
    /// of its own, from a helper that is older than it.
    public bool Older { get; } = older;

    /// True when the helper did not answer in time.
    public bool Silent { get; } = silent;

    /// True when the settings are not the ones the change was made from
    /// any more.
    public bool ChangedMeanwhile => Message.Contains("settings changed meanwhile");
}

/// The helper's local API: HTTP over the named pipe \\.\pipe\snake,
/// which only the system, administrators and the user who installed
/// the helper can open.
public sealed partial class HelperClient : IHelperApi, IDisposable
{
    public const string DefaultPipe = "snake";

    private readonly HttpClient http;

    public HelperClient(string pipeName = DefaultPipe)
    {
        var handler = new SocketsHttpHandler
        {
            // One request per connection keeps this simple: the pipe is local.
            PooledConnectionLifetime = TimeSpan.Zero,
            ConnectCallback = async (_, ct) =>
            {
                var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
                try
                {
                    await pipe.ConnectAsync(2000, ct);
                    return pipe;
                }
                catch
                {
                    pipe.Dispose();
                    throw;
                }
            },
        };
        http = new HttpClient(handler) { BaseAddress = new Uri("http://snake"), Timeout = Timeout.InfiniteTimeSpan };
    }

    public void Dispose() => http.Dispose();

    public Task<HelperStatus> StatusAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Get, "/v1/status", null, 15, ct);

    public async Task<ClientConfig> ConfigAsync(CancellationToken ct = default)
    {
        var c = await Call<ClientConfig>(HttpMethod.Get, "/v1/config", null, 15, ct);
        c.AdoptProfileSwitches();
        return c;
    }

    /// Saving waits while the helper starts the tunnels again.
    public Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default)
    {
        var settings = config.Sent();
        settings.Revision = null;
        return Call<HelperStatus>(HttpMethod.Put, "/v1/config" + (config.Revision is { } r ? "?revision=" + Uri.EscapeDataString(r) : ""), Json.Write(settings), 90, ct);
    }

    public async Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default)
    {
        var text = await Send(HttpMethod.Get, "/v1/records", null, 15, ct);
        // No connections yet: Go writes null.
        return JsonSerializer.Deserialize<List<FlowRecord>>(text, Json.Options) ?? [];
    }

    public Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default) =>
        Call<Verdict>(HttpMethod.Post, "/v1/test", Json.Write(new Dictionary<string, string> { ["app"] = appPath, ["name"] = name, ["dst"] = address }), 15, ct);

    public Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Post, "/v1/home/check", null, 15, ct);

    /// Starting waits while the adapter and the tunnels come up.
    public Task<HelperStatus> StartAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Post, "/v1/start", null, 90, ct);

    public Task<HelperStatus> StopAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Post, "/v1/stop", null, 30, ct);

    public Task<HelperStatus> PauseAsync(int minutes, CancellationToken ct = default) =>
        Call<HelperStatus>(HttpMethod.Post, "/v1/pause", Json.Write(new Dictionary<string, int> { ["minutes"] = minutes }), 15, ct);

    public Task<RulesCheck> CheckRulesAsync(string text, string mode, string? apps, int? cursor, CancellationToken ct = default) =>
        Call<RulesCheck>(HttpMethod.Post, "/v1/rules/check", Json.Write(new { text, mode, apps, cursor }), 10, ct);

    public Task<HelperStatus> RestartTunnelAsync(string id, CancellationToken ct = default) =>
        Call<HelperStatus>(HttpMethod.Post, $"/v1/tunnels/{Uri.EscapeDataString(id)}/restart", null, 15, ct);

    public async Task<TunnelHealth> CheckTunnelAsync(string id, CancellationToken ct = default)
    {
        try { return await Call<TunnelHealth>(HttpMethod.Post, $"/v1/tunnels/{Uri.EscapeDataString(id)}/check", null, 60, ct); }
        catch (HelperException e) when (e.Older)
        {
            throw new HelperException(Tr.T("the running helper is older and cannot check a tunnel; update Snake there"));
        }
    }

    public async Task<NetworkPath> PathAsync(string query, CancellationToken ct = default)
    {
        try { return await Call<NetworkPath>(HttpMethod.Get, "/v1/path?" + query, null, 30, ct); }
        // An older computer that is managed from here words it as something not allowed.
        catch (HelperException e) when (e.Older || e.Message == "this can only be done on the computer itself"
            // One from before the paths of exits looks for a policy.
            || query.StartsWith("exit=") && e.Message == "no such policy")
        {
            throw new HelperException(Tr.T("the running helper is older and cannot show the path; update Snake there"));
        }
    }

    public Task<RuleListImport> ReadListAsync(string text, CancellationToken ct = default) =>
        Known(Call<RuleListImport>(HttpMethod.Post, "/v1/lists/read", Json.Write(new { text }), 60, ct), OlderLists);

    public async Task<string> ListTextAsync(RuleList list, CancellationToken ct = default) =>
        (await Known(Call<RuleListText>(HttpMethod.Post, "/v1/lists/text", Json.Write(list), 60, ct), OlderLists)).Text;

    private static string OlderLists => Tr.T("the running helper is older and cannot read rule lists; update Snake there");

    public Task<List<LogLine>> LogsAsync(long after, CancellationToken ct = default) =>
        Known(Call<List<LogLine>>(HttpMethod.Get, $"/v1/logs?after={after}", null, 15, ct), Tr.T("the running helper is older and does not show its log; update Snake there"));

    public Task<LookupAnswer> LookupAsync(LookupQuestion question, CancellationToken ct = default) =>
        Known(Call<LookupAnswer>(HttpMethod.Post, "/v1/lookup", Json.Write(question), 60, ct), Tr.T("the running helper is older and cannot look up a name; update Snake there"));

    /// A call that a helper from before it does not know: older says so.
    private static async Task<T> Known<T>(Task<T> call, string older)
    {
        try { return await call; }
        catch (HelperException e) when (e.Older) { throw new HelperException(older); }
    }

    public async Task RestartHelperAsync(CancellationToken ct = default)
    {
        try { await Send(HttpMethod.Post, "/v1/restart", null, 10, ct); }
        catch (HelperException e) when (!e.NotRunning && (e.Message.Contains("404") || e.Message.Contains("POST /v1/start")))
        {
            // A helper from before this call (404 while routing, 503 "start it first" while stopped).
            throw new HelperException(Tr.T("This helper is older and cannot restart itself; update it on the Helper page."));
        }
    }

    public Task<HelperStatus> ResumeAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Post, "/v1/resume", null, 15, ct);

    public Task<SnakeyImport> SnakeyImportAsync(string invite, string deviceName, CancellationToken ct = default) =>
        Call<SnakeyImport>(HttpMethod.Post, "/v1/snakey/import", Json.Write(new Dictionary<string, string> { ["invite"] = invite, ["name"] = deviceName }), 15, ct);

    public async Task<List<PairServer>> PairNearbyAsync(CancellationToken ct = default)
    {
        try { return await Call<List<PairServer>>(HttpMethod.Get, "/v1/snakey/pair/nearby", null, 15, ct); }
        catch (HelperException e) when (!e.NotRunning && e.Message.Contains("404"))
        {
            throw new HelperException(Tr.T("This helper is older and cannot pair by icons; update it on the Helper page."));
        }
    }

    /// Finding and greeting the server can take a few seconds.
    public Task<PairJoin> PairJoinAsync(string where, string deviceName, CancellationToken ct = default) =>
        Call<PairJoin>(HttpMethod.Post, "/v1/snakey/pair/join", PairAnswer.Join(where, deviceName), 30, ct);

    /// An older server's owner may take a while to tap their answer.
    public Task<PairResult> PairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) =>
        Call<PairResult>(HttpMethod.Post, $"/v1/snakey/pair/join/{Uri.EscapeDataString(id)}/answer", answer.Body, 600, ct);

    public Task<RouterCopies> CopiesAsync(IReadOnlyList<int>? icons = null, CancellationToken ct = default) =>
        icons is null
            ? Call<RouterCopies>(HttpMethod.Get, "/v1/home/copies?icons=1", null, 20, ct)
            : Call<RouterCopies>(HttpMethod.Post, "/v1/home/copies/icons", Json.Write(new Dictionary<string, IReadOnlyList<int>> { ["icons"] = icons }), 20, ct);

    public async Task<List<Policy>> CopyAsync(List<string> names, string? id = null, CancellationToken ct = default) =>
        (await Call<CopiedPolicies>(HttpMethod.Post, "/v1/home/copies", Json.Write(new { names, id = id ?? "" }), 20, ct)).Policies;

    public async Task<ServerView> ServerAsync(CancellationToken ct = default)
    {
        try { return await Call<ServerView>(HttpMethod.Get, "/v1/server", null, 15, ct); }
        catch (HelperException e) when (!e.NotRunning && e.Message.Contains("404"))
        {
            throw new HelperException(Tr.T("This helper is older and cannot be a Snake Server; update it on the Helper page."), older: true);
        }
    }

    /// Answered once the servers have started again.
    public Task<ServerView> SetServerAsync(ServerConfig config, string? revision, CancellationToken ct = default) =>
        Call<ServerView>(HttpMethod.Put, "/v1/server" + (revision is null ? "" : "?revision=" + Uri.EscapeDataString(revision)), Json.Write(config), 90, ct);

    public Task<ServerPairing> ServerPairStartAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Post, "/v1/server/pair", PairAnswer.Wait, 15, ct);

    public Task<ServerPairing> ServerPairStatusAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Get, "/v1/server/pair", null, 15, ct);

    public Task<ServerPairing> ServerPairAnswerAsync(string id, bool match, CancellationToken ct = default) =>
        Call<ServerPairing>(HttpMethod.Post, $"/v1/server/pair/{Uri.EscapeDataString(id)}/answer", Json.Write(new Dictionary<string, bool> { ["match"] = match }), 15, ct);

    public Task ServerPairCancelAsync(string id, CancellationToken ct = default) =>
        Send(HttpMethod.Post, $"/v1/server/pair/{Uri.EscapeDataString(id)}/cancel", null, 15, ct);

    public async Task<VpnProfile> AddVpnClientAsync(ServerVpn vpn, string name, string host, CancellationToken ct = default)
    {
        var made = await Call<VpnProfile>(HttpMethod.Post, $"/v1/server/{vpn.Path()}/clients", Json.Write(new Dictionary<string, string> { ["name"] = name, ["host"] = host }), 90, ct);
        made.Vpn = vpn;
        return made;
    }

    public Task<ServerView> RemoveVpnClientAsync(ServerVpn vpn, string name, CancellationToken ct = default) =>
        Call<ServerView>(HttpMethod.Delete, $"/v1/server/{vpn.Path()}/clients/" + Uri.EscapeDataString(name), null, 90, ct);

    private async Task<T> Call<T>(HttpMethod method, string path, string? body, int seconds, CancellationToken ct) where T : class
    {
        var text = await Send(method, path, body, seconds, ct);
        try
        {
            return Json.Read<T>(text);
        }
        catch (JsonException e)
        {
            throw new HelperException(Tr.T("The helper's answer could not be read: ") + e.Message);
        }
    }

    private async Task<string> Send(HttpMethod method, string path, string? body, int seconds, CancellationToken ct)
    {
        (path, seconds) = Route(path, seconds, computer);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(TimeSpan.FromSeconds(seconds));
        using var req = new HttpRequestMessage(method, path);
        if (body is not null)
        {
            req.Content = new StringContent(body, Encoding.UTF8);
            req.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        }
        HttpResponseMessage resp;
        try
        {
            resp = await http.SendAsync(req, limit.Token);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new HelperException(Tr.F($"The helper did not answer within {seconds} seconds."), silent: true);
        }
        catch (HttpRequestException e) when (e.InnerException is TimeoutException or IOException or UnauthorizedAccessException)
        {
            if (e.InnerException is UnauthorizedAccessException)
                throw new HelperException(Tr.T("The helper runs for another user of this computer. Install it again from this account."));
            throw new HelperException(Tr.T("The helper is not running."), notRunning: true);
        }
        catch (HttpRequestException e)
        {
            throw new HelperException(Tr.T("The helper could not be reached: ") + e.Message, notRunning: true);
        }
        using (resp)
        {
            var text = await resp.Content.ReadAsStringAsync(limit.Token);
            if (resp.IsSuccessStatusCode) return text;
            string? said = null;
            try { said = JsonSerializer.Deserialize<Said>(text)?.Error; }
            catch (JsonException) { }
            throw new HelperException(said ?? Tr.F($"The helper answered {(int)resp.StatusCode}."), older: said is null && resp.StatusCode == System.Net.HttpStatusCode.NotFound);
        }
    }

    /// An error answer: {"error": "..."}, with other keys beside it at times.
    private sealed class Said
    {
        [System.Text.Json.Serialization.JsonPropertyName("error")] public string? Error { get; set; }
    }
}
