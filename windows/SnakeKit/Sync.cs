using System.Text.Json.Serialization;

namespace SnakeKit;

// Keeping this computer's policies the same as those of the person's other
// Windows and Android devices, through a home device (snake-core
// shared/homesync and daemon/devicesync.go). The helper does it, also while
// no app is open; the app shows how it goes and pairs.

/// Something the person should know about a sync (snake-core policysync.Notice).
public sealed class SyncNote
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("at")] public DateTimeOffset? At { get; set; }
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    /// The name of what was kept beside it.
    [JsonPropertyName("copy")] public string Copy { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("names")] public List<string> Names { get; set => field = value ?? []; } = [];

    /// null: this version of the app does not know what it is about.
    [JsonIgnore]
    public string? Text
    {
        get
        {
            var name = Name.ControlsShown();
            var copy = Copy.ControlsShown();
            switch (Kind)
            {
                case "policy_twice": return Tr.F($"\u201c{name}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{copy}\u201d, switched off.");
                case "list_twice": return Tr.F($"The rule list \u201c{name}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{copy}\u201d.");
                case "extension_twice": return Tr.F($"The extension \u201c{name}\u201d was changed on two devices at the same time. The other device\u2019s version is used, and the version of this device is kept as \u201c{copy}\u201d.");
                case "folder": return Tr.F($"The settings of the folder \u201c{name}\u201d were changed on two devices at the same time. The other device\u2019s are used.");
                case "exit": return Tr.F($"The exit \u201c{name}\u201d was changed on two devices at the same time. The other device\u2019s settings are used.");
                case "defaults": return Tr.T("The settings that all policies share were changed on two devices at the same time. The other device\u2019s are used.");
                case "order": return Tr.T("The order of the policies was changed on two devices at the same time. The other device\u2019s is used.");
                case "default_profile_deleted": return Tr.F($"The profile \u201c{name}\u201d was deleted on another device. It was the default profile here, so this device has none now. Check which policies are on.");
                case "tunnel": return Tr.F($"The tunnel \u201c{name}\u201d was changed on two devices at the same time. The other device\u2019s version is used.");
                case "tunnel_apart": return Tr.F($"The tunnel \u201c{name}\u201d is not the same on this device and on the others, so this device keeps its own and does not share it.");
                case "rules_kept": return Tr.F($"\u201c{name}\u201d was deleted on another device. The rules that you added to it on this device are kept as \u201c{copy}\u201d, switched off.");
                case "rules_apart": return Tr.F($"The rules of \u201c{name}\u201d were changed to version 2 on another device. The rules that you added to it on this device are kept as \u201c{copy}\u201d, switched off.");
                case "list_kept": return Tr.F($"The rule list \u201c{name}\u201d was changed to version 2 on another device. A policy in version 1 uses it and cannot read that, so it goes on with the list as it was, kept as \u201c{copy}\u201d.");
                case "tunnels_removed": return Tr.T("Another device removed the tunnels that your devices shared, so they are no longer synced. The tunnels on this device stay.");
                case "arrived_off":
                    var all = string.Join(", ", Names.Take(10).Select(n => n.ControlsShown())) + (Names.Count > 10 ? "\u2026" : "");
                    return Names.Count == 1
                        ? Tr.F($"\u201c{all}\u201d is a new policy from another device. It is switched off here, because this device does not sync which policies are on.")
                        : Tr.F($"These policies are new from other devices: {all}. They are switched off here, because this device does not sync which policies are on.");
                default: return null;
            }
        }
    }
}

/// How the sync of this computer goes (snake-core homesync.View).
public sealed partial class SyncView
{
    /// The home device's name; "": this computer does not sync.
    [JsonPropertyName("home")] public string Home { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("addr")] public string Addr { get; set => field = value ?? ""; } = "";
    /// This computer is the home device itself (SyncHome.cs).
    [JsonPropertyName("here")] public bool Here { get; set; }
    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("busy")] public bool Busy { get; set; }
    /// This computer can read what the devices share, and hand the key for
    /// it to another one.
    [JsonPropertyName("has_key")] public bool HasKey { get; set; }
    /// When a round last went through.
    [JsonPropertyName("last")] public DateTimeOffset? Last { get; set; }
    /// Why the last round did not.
    [JsonPropertyName("problem")] public string Problem { get; set => field = value ?? ""; } = "";
    /// What the person can do about it: one of the Needs words, or "".
    [JsonPropertyName("needs")] public string Needs { get; set => field = value ?? ""; } = "";
    /// Another device waits to hand over its key.
    [JsonPropertyName("key_from")] public string KeyFrom { get; set => field = value ?? ""; } = "";
    /// The device that joins these devices with iCloud.
    [JsonPropertyName("link_name")] public string LinkName { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("notes")] public List<SyncNote> Notes { get; set => field = value ?? []; } = [];
    /// What the helper remembers of the sync could not be read.
    [JsonPropertyName("file_error")] public string FileError { get; set => field = value ?? ""; } = "";
    /// The settings' revision, also while routing is stopped (see Revisions).
    [JsonPropertyName("revision")] public string? Revision { get; set; }
    /// Only in the answer to icons: why nothing came of them.
    [JsonPropertyName("error")] public string? Error { get; set; }

    public const string NeedsKey = "key", NeedsNew = "new", NeedsPairing = "pairing";

    /// This computer is paired with a home device. Also when that could not
    /// be read: then it may be.
    [JsonIgnore] public bool Paired => Home.Length > 0 || FileError.Length > 0;
}

/// The helper's calls about this computer's sync. (The home device's own
/// part, for the devices that sync through it, is another one.)
public partial interface IHelperApi
{
    Task<SyncView> SyncAsync(CancellationToken ct = default);
    Task<SyncView> SwitchSyncAsync(bool on, CancellationToken ct = default);
    /// Where the home device is now.
    Task<SyncView> MoveSyncAsync(string addr, CancellationToken ct = default);
    Task<SyncView> SyncNowAsync(CancellationToken ct = default);
    /// Puts what this computer has in the place of what the devices share.
    Task<SyncView> SyncAnewAsync(CancellationToken ct = default);
    Task<SyncView> ClearSyncNotesAsync(CancellationToken ct = default);
    /// Forgets the home device, and the key. The policies stay.
    Task<SyncView> EndSyncAsync(CancellationToken ct = default);

    /// Home devices on this network that wait for a device.
    Task<List<PairServer>> SyncNearbyAsync(CancellationToken ct = default);
    /// Connects to one (address or "snake-sync:" line); name is what it
    /// calls this computer. Its icons are always entered.
    Task<PairJoin> SyncPairAsync(string where, string name, CancellationToken ct = default);
    /// SyncView.Error says when nothing came of it.
    Task<SyncView> SyncPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default);
    /// Connects to the device that waits to hand over its key.
    Task<PairJoin> TakeSyncKeyAsync(string name, CancellationToken ct = default);
    Task<SyncView> TakeSyncKeyAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default);
    /// Hands this computer's key over to one other device, on which the
    /// person enters the icons, and how that goes.
    Task<ServerPairing> GiveSyncKeyAsync(CancellationToken ct = default);
    Task<ServerPairing> GiveSyncKeyStatusAsync(CancellationToken ct = default);
    Task GiveSyncKeyCancelAsync(string id, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<SyncView> SyncAsync(CancellationToken ct = default) =>
        Newer(Call<SyncView>(HttpMethod.Get, "/v1/sync", null, 15, ct), Tr.T("sync policies"));

    // These wait for a round under way.
    public Task<SyncView> SwitchSyncAsync(bool on, CancellationToken ct = default) => Call<SyncView>(HttpMethod.Put, "/v1/sync", Json.Write(new { on }), 90, ct);

    public Task<SyncView> MoveSyncAsync(string addr, CancellationToken ct = default) => Call<SyncView>(HttpMethod.Put, "/v1/sync", Json.Write(new { addr }), 90, ct);

    public Task<SyncView> SyncNowAsync(CancellationToken ct = default) => Call<SyncView>(HttpMethod.Post, "/v1/sync/now", null, 90, ct);

    public Task<SyncView> SyncAnewAsync(CancellationToken ct = default) => Call<SyncView>(HttpMethod.Post, "/v1/sync/anew", null, 90, ct);

    public Task<SyncView> ClearSyncNotesAsync(CancellationToken ct = default) => Call<SyncView>(HttpMethod.Post, "/v1/sync/notes/clear", null, 90, ct);

    public Task<SyncView> EndSyncAsync(CancellationToken ct = default) => Call<SyncView>(HttpMethod.Delete, "/v1/sync", null, 90, ct);

    public Task<List<PairServer>> SyncNearbyAsync(CancellationToken ct = default) => Call<List<PairServer>>(HttpMethod.Get, "/v1/sync/nearby", null, 15, ct);

    public Task<PairJoin> SyncPairAsync(string where, string name, CancellationToken ct = default) =>
        Call<PairJoin>(HttpMethod.Post, "/v1/sync/pair", PairAnswer.Join(where, name), 30, ct);

    public Task<SyncView> SyncPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Post, $"/v1/sync/pair/{Uri.EscapeDataString(id)}/answer", answer.Body, 90, ct);

    public Task<PairJoin> TakeSyncKeyAsync(string name, CancellationToken ct = default) =>
        Call<PairJoin>(HttpMethod.Post, "/v1/sync/key/take", Json.Write(new { name }), 30, ct);

    public Task<SyncView> TakeSyncKeyAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Post, $"/v1/sync/key/take/{Uri.EscapeDataString(id)}/answer", answer.Body, 90, ct);

    public Task<ServerPairing> GiveSyncKeyAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Post, "/v1/sync/key/give", PairAnswer.Wait, 15, ct);

    public Task<ServerPairing> GiveSyncKeyStatusAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Get, "/v1/sync/key/give", null, 15, ct);

    public Task GiveSyncKeyCancelAsync(string id, CancellationToken ct = default) =>
        Send(HttpMethod.Post, $"/v1/sync/key/give/{Uri.EscapeDataString(id)}/cancel", null, 15, ct);
}

public static partial class Snakey
{
    /// What the QR code of a home device that waits starts with.
    public const string SyncPrefix = "snake-sync:";

    /// The address to give the helper from typed or pasted text, as
    /// PairTarget does for a server.
    public static string? SyncTarget(string? text) => Target(text, SyncPrefix);
}
