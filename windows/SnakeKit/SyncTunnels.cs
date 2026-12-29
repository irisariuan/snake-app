using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// The tunnels that the devices share, with their keys (snake-core
/// homesync.Tunnels). No key goes to the others unless the person saves
/// that tunnel for all devices.
public sealed class SyncTunnels
{
    /// This computer has what is saved for all devices.
    [JsonPropertyName("on")] public bool On { get; set; }
    /// This computer's tunnels that are saved for all devices, also while
    /// it is off here.
    [JsonPropertyName("saved")] public List<string> Saved { get; set => field = value ?? []; } = [];
    /// By an exit's uid, where it is something else than ShareSaved.
    [JsonPropertyName("shares")] public Dictionary<string, string> Shares { get; set => field = value ?? []; } = [];
    /// Why the tunnels are not the same everywhere, though the policies are.
    [JsonPropertyName("problem")] public string Problem { get; set => field = value ?? ""; } = "";

    public const string ShareSaved = "saved", ShareOwn = "own", ShareAll = "all";

    /// The other devices can have it from this computer, and it is on here.
    public bool IsSaved(string tunnel) => On && Saved.Contains(tunnel);

    /// Which tunnels of an exit the devices share.
    public string ShareOf(Exit e) => Shares.GetValueOrDefault(e.Uid(), ShareSaved);

    /// Of these tunnels, those that the other devices cannot have: also
    /// what was saved before it was switched off here is with them.
    public List<string> OnlyHere(IEnumerable<string> tunnels, ClientConfig c) =>
        [.. tunnels.Where(t => !Saved.Contains(t) && c.Tunnels.Exists(x => x.Id == t))];

    /// What to ask about before an exit is saved with these tunnels and
    /// this share: when the devices share its whole list, those of it that
    /// only this computer has. was: as it is now. When it shared all
    /// already, only what is added to it.
    public List<string> ToAsk(Exit was, List<string> tunnels, string share, ClientConfig c) =>
        was.Uid().Length == 0 || was.OnlyHere() || share != ShareAll ? [] : OnlyHere(ShareOf(was) == ShareAll ? tunnels.Except(was.Tunnels) : tunnels, c);

    /// The person saves these for all devices, or takes them out.
    public void Save(IReadOnlyCollection<string> tunnels, bool save)
    {
        if (tunnels.Count == 0 || (!save && !On)) return;
        On = true;
        Saved = save ? [.. Saved.Union(tunnels)] : [.. Saved.Except(tunnels)];
    }

    /// The helper leaves out what is as usual.
    public void SetShare(string exit, string share)
    {
        if (share == ShareSaved) Shares.Remove(exit);
        else Shares[exit] = share;
    }
}

public sealed partial class SyncView
{
    [JsonPropertyName("tunnels")] public SyncTunnels Tunnels { get; set => field = value ?? new(); } = new();

    /// It syncs, or would if nothing were in the way.
    [JsonIgnore] public bool Syncs => On && Home.Length > 0 && FileError.Length == 0;
}

public static class SyncTunnelMarks
{
    /// What the synced devices know it by; "": it was not synced yet.
    public static string Uid(this Exit e) => Word(e.Extra, "uid");

    /// What the synced devices know a missing tunnel by.
    public static string Id(this Missing m) => Word(m.Extra, "id");

    private static string Word(Dictionary<string, JsonElement>? extra, string key) =>
        extra is not null && extra.TryGetValue(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";

    /// The tunnels of other devices that the exits name and this one lacks,
    /// each once.
    public static List<Missing> MissingTunnels(this ClientConfig c) =>
        [.. c.Exits.SelectMany(e => e.Missing).Where(m => m.Kind == Missing.Tunnel && !m.IsElsewhere && m.Id().Length > 0).DistinctBy(m => m.Id())];
}

public partial interface IHelperApi
{
    /// Whether this computer has the tunnels that are saved for all
    /// devices. remove, with off: nobody shares them any more.
    Task<SyncView> ShareTunnelsAsync(bool on, bool remove, CancellationToken ct = default);
    Task<SyncView> SaveTunnelsAsync(List<string> tunnels, bool on, CancellationToken ct = default);
    /// exit: its uid. save: tunnels to save for all devices too.
    Task<SyncView> SetTunnelShareAsync(string exit, string share, List<string> save, CancellationToken ct = default);
    /// Uses a tunnel of this computer in the place of one that its exits lack.
    Task<SyncView> UseTunnelForAsync(string tunnel, string missing, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<SyncView> ShareTunnelsAsync(bool on, bool remove, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Put, "/v1/sync/tunnels", Json.Write(new { on, remove }), 90, ct);

    public Task<SyncView> SaveTunnelsAsync(List<string> tunnels, bool on, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Post, "/v1/sync/tunnels/save", Json.Write(new { tunnels, on }), 90, ct);

    public Task<SyncView> SetTunnelShareAsync(string exit, string share, List<string> save, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Put, "/v1/sync/tunnels/share", Json.Write(new { exit, share, save }), 90, ct);

    public Task<SyncView> UseTunnelForAsync(string tunnel, string missing, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Post, "/v1/sync/tunnels/use", Json.Write(new { tunnel, missing }), 90, ct);
}
