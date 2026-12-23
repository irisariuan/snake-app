using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

// Following a router (snake-core daemon/follow.go): a profile of this
// computer has the policies of a saved router that apply to it, also away
// from home, and goes along with their changes. The router's owner allows it
// on the router's page. What is the router's is marked "from"; the switches,
// the folder and the place in the list are the person's. The same as
// mac/Sources/SnakeKit/Follow.swift.

/// Where a policy, a profile or a rule list comes from.
public sealed class Origin
{
    /// The saved router's key.
    [JsonPropertyName("router")] public string Router { get; set; } = "";
    /// A policy's number at the router.
    [JsonPropertyName("id")] public int? Id { get; set; }
    /// A rule list's name at the router.
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// A router the computer follows, or asked to.
public sealed class FollowStatus
{
    /// Any other state: nobody answered.
    public const string Ok = "ok", Waiting = "waiting", Refused = "refused";

    [JsonPropertyName("router")] public string Router { get; set; } = "";
    /// The profile with its policies; null until the router's owner decided.
    [JsonPropertyName("profile")] public int? Profile { get; set; }
    [JsonPropertyName("state")] public string State { get; set; } = "";
    /// Why the router was not reached, or its policies are not used.
    [JsonPropertyName("problem")] public string? Problem { get; set; }
    /// The router takes changes of its policies from this computer.
    [JsonPropertyName("may_edit")] public bool? MayEdit { get; set; }
    /// When the router answered last, and when its policies changed.
    [JsonPropertyName("checked")] public DateTimeOffset? Checked { get; set; }
    [JsonPropertyName("changed")] public DateTimeOffset? Changed { get; set; }

    [JsonIgnore] public bool IsWaiting => State == Waiting;

    /// In a few words, for the list of routers.
    [JsonIgnore]
    public string Text => State switch
    {
        Ok => string.IsNullOrEmpty(Problem) ? Tr.T("Followed") : Tr.T("Followed, with a problem"),
        Waiting => Tr.T("Waiting to be allowed"),
        Refused => Tr.T("Not allowed"),
        _ => Tr.T("Not answered"),
    };
}

/// All there is to show of a followed router.
public sealed class FollowDetail
{
    /// Instead of a tunnel of the computer.
    public const string Via = "/via", Block = "/block";

    /// A tunnel of the router, and what it is on this computer.
    public sealed class Tunnel
    {
        [JsonPropertyName("id")] public string Id { get; set; } = "";
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        /// A tunnel of the computer, Via, Block or "": the one of the same name.
        [JsonPropertyName("choice")] public string Choice { get; set => field = value ?? ""; } = "";
        /// What that comes to.
        [JsonPropertyName("now")] public string Now { get; set => field = value ?? ""; } = "";
    }

    /// What of a policy is not here as on the router.
    public sealed class PolicyNotes
    {
        /// The policy here.
        [JsonPropertyName("id")] public int Id { get; set; }
        [JsonPropertyName("notes")] public List<string> Notes { get; set => field = value ?? []; } = [];
        /// Its kill switch is on here whatever the router says, as a tunnel
        /// of it is not on this computer: it cannot be changed from here.
        [JsonPropertyName("kill_forced")] public bool? KillForced { get; set; }
    }

    [JsonPropertyName("router")] public string Router { get; set; } = "";
    /// How many of the router's policies are for other devices.
    [JsonPropertyName("others")] public int? Others { get; set; }
    [JsonPropertyName("tunnels")] public List<Tunnel> Tunnels { get; set => field = value ?? []; } = [];
    [JsonPropertyName("policies")] public List<PolicyNotes> Policies { get; set => field = value ?? []; } = [];

    /// The choices to send: those that are not automatic.
    [JsonIgnore] public Dictionary<string, string> Choices => Tunnels.Where(t => t.Choice.Length > 0).ToDictionary(t => t.Id, t => t.Choice);
}

/// The helper's answer about what is followed.
public sealed class FollowInfo
{
    /// What the router's page shows of this computer. The code is empty
    /// before it asked a router.
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("code")] public string? Code { get; set; }
    [JsonPropertyName("follows")] public List<FollowDetail> Follows { get; set => field = value ?? []; } = [];

    public FollowDetail? Of(string router) => Follows.Find(f => f.Router == router);

    public FollowDetail.PolicyNotes? NotesOf(int policy) => Follows.SelectMany(f => f.Policies).FirstOrDefault(p => p.Id == policy);
}

public static class Following
{
    public static FollowStatus? FollowOf(this HelperStatus s, string router) => s.Follows.Find(f => f.Router == router);

    /// Whether changes of a followed policy are the router's to make now.
    public static bool MayEdit(this HelperStatus s, Policy p) => p.From is { } from && s.FollowOf(from.Router)?.MayEdit == true;

    /// The guess shown when a router is asked.
    public static void AskToFollow(this HelperStatus s, string router)
    {
        if (s.FollowOf(router) is { } f) (f.State, f.Problem) = (FollowStatus.Waiting, null);
        else s.Follows.Add(new FollowStatus { Router = router, State = FollowStatus.Waiting });
    }

    public static void NotFollowing(this HelperStatus s, string router) => s.Follows.RemoveAll(f => f.Router == router);

    public static List<Policy> PoliciesFrom(this ClientConfig c, string router) => c.Policies.FindAll(p => p.From?.Router == router);

    /// Following ended. remove: what was the router's goes; else it stays
    /// as the person's own.
    public static void StopFollowing(this ClientConfig c, string router, bool remove)
    {
        if (!remove)
        {
            foreach (var p in c.Policies.Where(p => p.From?.Router == router)) p.From = null;
            foreach (var p in c.Profiles.Where(p => p.From?.Router == router)) p.From = null;
            foreach (var l in c.RuleLists.Where(l => l.From?.Router == router)) l.From = null;
            return;
        }
        var gone = c.PoliciesFrom(router).Select(p => p.Id).ToHashSet();
        foreach (var id in c.Profiles.Where(p => p.From?.Router == router).Select(p => p.Id).ToList()) c.RemoveProfile(id);
        c.Policies.RemoveAll(p => gone.Contains(p.Id));
        foreach (var p in c.Profiles) p.Policies.RemoveAll(gone.Contains);
        c.RuleLists.RemoveAll(l => l.From?.Router == router && c.PoliciesWithList(l.Name).Count == 0);
    }

    /// A followed policy as changed here, with what is the person's as it is.
    public static void PutFollowed(this ClientConfig c, Policy changed)
    {
        var at = c.Policies.FindIndex(p => p.Id == changed.Id);
        if (at < 0) return;
        var p = changed.Copy();
        (p.Enabled, p.Folder) = (c.Policies[at].Enabled, c.Policies[at].Folder);
        c.Policies[at] = p;
    }

    /// Saves what this computer keeps itself of a followed policy: its switch,
    /// its folder and its profiles. Only what was changed since the editor
    /// opened it is taken from there, so nothing older than what is here is
    /// saved.
    public static void SaveOwn(this ClientConfig c, Policy own, Policy opened, HashSet<int> profiles, HashSet<int> were)
    {
        if (c.Policies.Find(x => x.Id == own.Id)?.Copy() is not { } p) return;
        if (own.Enabled != opened.Enabled) p.Enabled = own.Enabled;
        if (own.Folder != opened.Folder) p.Folder = own.Folder;
        c.Put(p);
        var now = c.Profiles.Where(x => x.Policies.Contains(own.Id)).Select(x => x.Id);
        c.SetProfilesOf(own.Id, now.Union(profiles.Except(were)).Except(were.Except(profiles)).ToList());
    }

    /// All but what is the person's (the switch and the folder) is the same.
    public static bool SameOnRouter(this Policy a, Policy b)
    {
        var x = a.Copy();
        (x.Enabled, x.Folder) = (b.Enabled, b.Folder);
        return Json.Write(x) == Json.Write(b);
    }

    public static Policy Copy(this Policy p) => Json.Read<Policy>(Json.Write(p));
}

public partial interface IHelperApi
{
    /// What is followed.
    Task<FollowInfo> FollowingAsync(CancellationToken ct = default);
    /// Asks a saved router to be allowed to follow its policies.
    Task<HelperStatus> FollowAsync(string router, string name, CancellationToken ct = default);
    /// remove: the router's policies go; else they stay as the person's own.
    Task<HelperStatus> StopFollowingAsync(string router, bool remove, CancellationToken ct = default);
    /// What this computer uses for the router's tunnels, by their ids there.
    Task<HelperStatus> FollowTunnelsAsync(string router, Dictionary<string, string> tunnels, CancellationToken ct = default);
    /// Changes a followed policy on its router (was: as it was read here).
    Task<HelperStatus> EditFollowedAsync(Policy was, Policy policy, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    private static string OlderFollow => Tr.T("The Snake that runs the policies is older and cannot follow a router. Update it first.");

    public Task<FollowInfo> FollowingAsync(CancellationToken ct = default) =>
        Known(Call<FollowInfo>(HttpMethod.Get, "/v1/follow", null, 15, ct), OlderFollow);

    // They wait for the router, and while the tunnels start again.

    public Task<HelperStatus> FollowAsync(string router, string name, CancellationToken ct = default) =>
        Known(Call<HelperStatus>(HttpMethod.Post, "/v1/follow", Json.Write(new { router, name }), 90, ct), OlderFollow);

    public Task<HelperStatus> StopFollowingAsync(string router, bool remove, CancellationToken ct = default) =>
        Known(Call<HelperStatus>(HttpMethod.Post, "/v1/follow/stop", Json.Write(new { router, remove }), 90, ct), OlderFollow);

    public Task<HelperStatus> FollowTunnelsAsync(string router, Dictionary<string, string> tunnels, CancellationToken ct = default) =>
        Known(Call<HelperStatus>(HttpMethod.Post, "/v1/follow/tunnels", Json.Write(new { router, tunnels }), 90, ct), OlderFollow);

    public Task<HelperStatus> EditFollowedAsync(Policy was, Policy policy, CancellationToken ct = default) =>
        Known(Call<HelperStatus>(HttpMethod.Post, "/v1/follow/edit", Json.Write(new Dictionary<string, Policy> { ["base"] = was, ["policy"] = policy }), 90, ct), OlderFollow);
}
