using System.IO.Pipes;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace SnakeKit;

/// What the app needs from the helper.
public interface IHelperApi
{
    Task<HelperStatus> StatusAsync(CancellationToken ct = default);
    Task<ClientConfig> ConfigAsync(CancellationToken ct = default);
    Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default);
    Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default);
    Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default);
    Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default);
}

/// The helper is not there, or it said no.
public sealed class HelperException(string message, bool notRunning = false) : Exception(message)
{
    /// True when nothing answers on the helper's pipe: it is not
    /// installed, or not running.
    public bool NotRunning { get; } = notRunning;
}

/// The helper's local API: HTTP over the named pipe \\.\pipe\snake,
/// which only the system, administrators and the user who installed
/// the helper can open.
public sealed class HelperClient : IHelperApi, IDisposable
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

    public Task<ClientConfig> ConfigAsync(CancellationToken ct = default) => Call<ClientConfig>(HttpMethod.Get, "/v1/config", null, 15, ct);

    /// Saving waits while the helper starts the tunnels again.
    public Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default) =>
        Call<HelperStatus>(HttpMethod.Put, "/v1/config", Json.Write(config), 90, ct);

    public async Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default)
    {
        var text = await Send(HttpMethod.Get, "/v1/records", null, 15, ct);
        // No connections yet: Go writes null.
        return JsonSerializer.Deserialize<List<FlowRecord>>(text, Json.Options) ?? [];
    }

    public Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default) =>
        Call<Verdict>(HttpMethod.Post, "/v1/test", Json.Write(new Dictionary<string, string> { ["app"] = appPath, ["name"] = name, ["dst"] = address }), 15, ct);

    public Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default) => Call<HelperStatus>(HttpMethod.Post, "/v1/home/check", null, 15, ct);

    private async Task<T> Call<T>(HttpMethod method, string path, string? body, int seconds, CancellationToken ct) where T : class
    {
        var text = await Send(method, path, body, seconds, ct);
        try
        {
            return Json.Read<T>(text);
        }
        catch (JsonException e)
        {
            throw new HelperException("The helper's answer could not be read: " + e.Message);
        }
    }

    private async Task<string> Send(HttpMethod method, string path, string? body, int seconds, CancellationToken ct)
    {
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
            throw new HelperException($"The helper did not answer within {seconds} seconds.");
        }
        catch (HttpRequestException e) when (e.InnerException is TimeoutException or IOException or UnauthorizedAccessException)
        {
            if (e.InnerException is UnauthorizedAccessException)
                throw new HelperException("The helper runs for another user of this computer. Install it again from this account.");
            throw new HelperException("The helper is not running.", notRunning: true);
        }
        catch (HttpRequestException e)
        {
            throw new HelperException("The helper could not be reached: " + e.Message, notRunning: true);
        }
        using (resp)
        {
            var text = await resp.Content.ReadAsStringAsync(limit.Token);
            if (resp.IsSuccessStatusCode) return text;
            string? said = null;
            try { said = JsonSerializer.Deserialize<Dictionary<string, string>>(text)?.GetValueOrDefault("error"); }
            catch (JsonException) { }
            throw new HelperException(said ?? $"The helper answered {(int)resp.StatusCode}.");
        }
    }
}
