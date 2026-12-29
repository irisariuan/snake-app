using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

// What is up to this computer while it syncs (snake-core shared/policysync
// own.go and keep.go).

/// Something that can be only on this computer (snake-core policysync.KeptItem).
public sealed class SyncItem
{
    /// policy, profile, folder, list, mitm_list, extension or exit.
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("here")] public bool Here { get; set; }
    /// The folder that keeps it here; "": it is kept by itself.
    [JsonPropertyName("folder")] public string Folder { get; set => field = value ?? ""; } = "";
    /// The other devices have a version of their own.
    [JsonPropertyName("there")] public bool There { get; set; }
    /// Theirs comes with the next round.
    [JsonPropertyName("taking")] public bool Taking { get; set; }

    /// Its switch is on. One that takes the others' version is on its way back.
    [JsonIgnore] public bool Stays => Here && !Taking;
    [JsonIgnore] public string Shown => Name.Length > 0 ? Name.ControlsShown() : Id.ControlsShown();

    /// How it is with the other devices; null: the same as here.
    [JsonIgnore]
    public string? Text => this switch
    {
        { Taking: true } => Tr.T("The version of your other devices comes with the next sync. What you change here until then is not kept."),
        { Folder.Length: > 0 } => Tr.F($"Its folder \u201c{Folder.ControlsShown()}\u201d is only on this device."),
        { Here: true, There: true } => Tr.T("Your other devices go on with a version of their own."),
        { Here: true } => Tr.T("Your other devices do not have it."),
        _ => null,
    };
}

/// A policy on all devices whose changes here do not go to the others
/// (snake-core policysync.Waiting).
public sealed class SyncWaiting
{
    public sealed class Reason
    {
        [JsonPropertyName("kind")] public string Kind { get; set; } = "";
        [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
        /// The thing that it uses; null for another reason.
        [JsonPropertyName("item")] public SyncItem? Uses { get; set; }

        [JsonIgnore]
        public string Text
        {
            get
            {
                var name = Name.ControlsShown();
                return Kind switch
                {
                    "uses" => Tr.F($"\u201c{name}\u201d is only on this device, and this policy uses it. Your other devices keep the version of the policy that they have."),
                    "all_sites" => Tr.T("Without the rules that are only on this device, the policy would take every site of its apps. Your other devices keep the version of the policy that they have."),
                    "all_apps" => Tr.T("Without the apps that are only on this device, the policy would count for every app. Your other devices keep the version of the policy that they have."),
                    "mitm" => Tr.T("Without the rules that are only on this device, the MITM rules of the policy would count for traffic that no policy takes. Your other devices keep the version of the policy that they have."),
                    "tag" => Tr.F($"A rule uses the app name \u201c{name}\u201d, and the app with that name is only on this device. Your other devices keep the version of the policy that they have."),
                    _ => Tr.T("Your other devices keep the version of the policy that they have."),
                };
            }
        }
    }

    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("why")] public List<Reason> Why { get; set => field = value ?? []; } = [];
}

/// What can be only on this computer, and what waits because of it
/// (snake-core policysync.KeptHere).
public sealed class SyncKept
{
    [JsonPropertyName("items")] public List<SyncItem> Items { get; set => field = value ?? []; } = [];
    [JsonPropertyName("waits")] public List<SyncWaiting> Waits { get; set => field = value ?? []; } = [];

    public SyncItem? Find(string kind, string id) => Items.Find(i => i.Kind == kind && i.Id == id);
}

/// A switch that is not the same here and on the other devices (snake-core
/// policysync.SwitchChange).
public sealed class SwitchChange
{
    [JsonPropertyName("name")] public string Name { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("folder")] public bool Folder { get; set; }
    [JsonPropertyName("profile")] public string Profile { get; set => field = value ?? ""; } = "";
    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("id")] public string Id { get; set => field = value ?? ""; } = "";

    /// What becomes of it here.
    [JsonIgnore]
    public string Text
    {
        get
        {
            var name = Name.ControlsShown();
            var profile = Profile.ControlsShown();
            if (Folder) return On ? Tr.F($"The folder \u201c{name}\u201d: on") : Tr.F($"The folder \u201c{name}\u201d: off");
            if (profile.Length > 0) return On ? Tr.F($"\u201c{name}\u201d in the profile \u201c{profile}\u201d: on") : Tr.F($"\u201c{name}\u201d in the profile \u201c{profile}\u201d: off");
            return On ? Tr.F($"\u201c{name}\u201d: on") : Tr.F($"\u201c{name}\u201d: off");
        }
    }
}

/// What the person has to say before something is only here, or on all
/// devices again (snake-core policysync.Ask).
public sealed class SyncAsk
{
    [JsonPropertyName("asks")] public string Asks { get; set; } = "";
    /// They keep the other devices from doing without it.
    [JsonPropertyName("used_by")] public List<string> UsedBy { get; set => field = value ?? []; } = [];
    /// Only this computer has these.
    [JsonPropertyName("alone")] public List<string> Alone { get; set => field = value ?? []; } = [];
    [JsonPropertyName("both")] public bool Both { get; set; }

    public const string AsksKeep = "keep", AsksWhich = "which";
    public const string Keep = "keep", Remove = "remove", Share = "share", ShareAll = "share_all", Take = "take", KeepBoth = "both";
    /// Whose settings for encrypted DNS count.
    public const string Here = "here", There = "there";
}

/// What the helper asks before it makes a choice; one of them is there.
public sealed record SyncQuestion(List<SwitchChange> Changes, bool DnsDiffers, SyncAsk? Item);

public sealed partial class SyncView
{
    /// Which policies are on is up to this computer, and so are the
    /// settings for encrypted DNS.
    [JsonPropertyName("own_switches")] public bool OwnSwitches { get; set; }
    [JsonPropertyName("own_dns")] public bool OwnDns { get; set; }

    // Only in the answer to a choice: what it asks first (TakeQuestion).
    [JsonPropertyName("changes")] public List<SwitchChange>? Changes { get; set; }
    [JsonPropertyName("differs")] public bool? Differs { get; set; }
    [JsonPropertyName("ask")] public SyncAsk? Ask { get; set; }

    /// Takes out what the helper asks; null: the choice is made.
    public SyncQuestion? TakeQuestion()
    {
        var asks = Changes is { Count: > 0 } || Differs == true || Ask is not null ? new SyncQuestion(Changes ?? [], Differs == true, Ask) : null;
        (Changes, Differs, Ask) = (null, null, null);
        return asks;
    }
}

public partial interface IHelperApi
{
    /// own: this computer has its own switches. agreed: what the person saw that syncing them changes here.
    Task<SyncView> OwnSwitchesAsync(bool own, List<SwitchChange> agreed, CancellationToken ct = default);
    /// which: whose settings count when they are synced again, SyncAsk.Here or There; "": not said.
    Task<SyncView> OwnDnsAsync(bool own, string which, CancellationToken ct = default);
    Task<SyncKept> SyncKeptAsync(CancellationToken ct = default);
    /// answer: one of SyncAsk's, or "" when nothing was asked yet.
    Task<SyncView> KeepHereAsync(string kind, string id, bool here, string answer, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<SyncView> OwnSwitchesAsync(bool own, List<SwitchChange> agreed, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Put, "/v1/sync/switches", Json.Write(new { own, agreed }), 90, ct);

    public Task<SyncView> OwnDnsAsync(bool own, string which, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Put, "/v1/sync/dns", Json.Write(new { own, which }), 90, ct);

    public Task<SyncKept> SyncKeptAsync(CancellationToken ct = default) =>
        Newer(Call<SyncKept>(HttpMethod.Get, "/v1/sync/items", null, 30, ct), Tr.T("sync policies"));

    public Task<SyncView> KeepHereAsync(string kind, string id, bool here, string answer, CancellationToken ct = default) =>
        Call<SyncView>(HttpMethod.Put, "/v1/sync/items", Json.Write(new { kind, id, here, answer }), 90, ct);
}

public static class OnlyHereMarks
{
    /// The policy is only on this computer, by its own mark (made by the
    /// core) or that of a folder it is in. As config.OnlyHere in snake-core;
    /// the marks stay when the computer no longer syncs.
    public static bool OnlyHere(this ClientConfig c, Policy p) =>
        p.From is null && (Marked(p.Extra) || c.FolderChain(p.Folder).Any(f => f.From is null && Marked(f.Extra)));

    /// The same for an exit, by its own mark.
    public static bool OnlyHere(this Exit e) => Marked(e.Extra);

    private static bool Marked(Dictionary<string, JsonElement>? extra) => extra is not null && extra.TryGetValue("only_here", out var mark) && mark.ValueKind == JsonValueKind.True;
}
