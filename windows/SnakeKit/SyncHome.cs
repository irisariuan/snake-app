using System.Text.Json.Serialization;

namespace SnakeKit;

// This computer as the home device: the person's other devices leave what they
// share on it, locked (snake-core shared/synchome). It has no key for it,
// unless it syncs too (Sync.cs).

/// A version of what the devices keep here (snake-core synchome.Info).
public sealed class SyncCopy
{
    /// "": nothing is kept yet.
    [JsonPropertyName("tag")] public string Tag { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("at")] public DateTimeOffset At { get; set; }
    /// The device that wrote it.
    [JsonPropertyName("by")] public string By { get; set => field = value ?? ""; } = "";
}

public sealed class SyncHomeStatus : PartStatus;

/// Which devices sync here, and what they keep (snake-core synchome.HomeView).
public sealed class SyncHomeView
{
    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("port")] public int Port { get; set; }
    [JsonPropertyName("devices")] public List<Controller> Devices { get; set => field = value ?? []; } = [];
    [JsonPropertyName("status")] public SyncHomeStatus Status { get; set => field = value ?? new(); } = new();
    /// Its file cannot be read; nothing can be changed until it is mended.
    [JsonPropertyName("file_error")] public string FileError { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("doc")] public SyncCopy Doc { get; set => field = value ?? new(); } = new();
    /// Earlier versions, the newest first.
    [JsonPropertyName("copies")] public List<SyncCopy> Copies { get; set => field = value ?? []; } = [];
    /// What is kept cannot be read: an earlier version can be put back, or it
    /// begins anew. Trouble says more.
    [JsonPropertyName("damaged")] public bool Damaged { get; set; }
    [JsonPropertyName("trouble")] public string Trouble { get; set => field = value ?? ""; } = "";
}

/// The helper's calls about it. They work only while routing runs.
public partial interface IHelperApi
{
    Task<SyncHomeView> SyncHomeAsync(CancellationToken ct = default);
    Task<SyncHomeView> SetSyncHomeAsync(bool on, int port, CancellationToken ct = default);
    Task<SyncHomeView> RemoveSyncDeviceAsync(string name, CancellationToken ct = default);
    /// Puts an earlier version back.
    Task<SyncHomeView> RestoreSyncAsync(string tag, CancellationToken ct = default);
    /// Forgets what is kept, with the earlier versions.
    Task<SyncHomeView> ClearSyncHomeAsync(CancellationToken ct = default);
    /// Waits for one device, on which the person enters the icons.
    Task<ServerPairing> SyncHomePairAsync(CancellationToken ct = default);
    Task<ServerPairing> SyncHomePairStatusAsync(CancellationToken ct = default);
    Task SyncHomePairCancelAsync(string id, CancellationToken ct = default);
    /// This computer syncs too, through itself. name: how it is listed.
    Task<SyncView> SyncHereAsync(string name, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<SyncHomeView> SyncHomeAsync(CancellationToken ct = default) =>
        Newer(Call<SyncHomeView>(HttpMethod.Get, "/v1/sync/home", null, 15, ct), Tr.T("sync policies"));

    public Task<SyncHomeView> SetSyncHomeAsync(bool on, int port, CancellationToken ct = default) =>
        Call<SyncHomeView>(HttpMethod.Put, "/v1/sync/home", Json.Write(new { on, port }), 15, ct);

    public Task<SyncHomeView> RemoveSyncDeviceAsync(string name, CancellationToken ct = default) =>
        Call<SyncHomeView>(HttpMethod.Delete, "/v1/sync/home/devices/" + Uri.EscapeDataString(name), null, 15, ct);

    public Task<SyncHomeView> RestoreSyncAsync(string tag, CancellationToken ct = default) =>
        Call<SyncHomeView>(HttpMethod.Post, "/v1/sync/home/restore", Json.Write(new { tag }), 15, ct);

    public Task<SyncHomeView> ClearSyncHomeAsync(CancellationToken ct = default) => Call<SyncHomeView>(HttpMethod.Post, "/v1/sync/home/clear", null, 15, ct);

    public Task<ServerPairing> SyncHomePairAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Post, "/v1/sync/home/pair", PairAnswer.Wait, 15, ct);

    public Task<ServerPairing> SyncHomePairStatusAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Get, "/v1/sync/home/pair", null, 15, ct);

    public Task SyncHomePairCancelAsync(string id, CancellationToken ct = default) =>
        Send(HttpMethod.Post, $"/v1/sync/home/pair/{Uri.EscapeDataString(id)}/cancel", null, 15, ct);

    public Task<SyncView> SyncHereAsync(string name, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Post, "/v1/sync/here", Json.Write(new { name }), 90, ct);
}
