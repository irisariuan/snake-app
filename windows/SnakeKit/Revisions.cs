using System.Text.Json.Nodes;

namespace SnakeKit;

/// The helper's settings can be changed by several apps: this computer's
/// and those that manage it. A save names the revision of the settings it
/// was made from, and the helper refuses it when they changed meanwhile.
public sealed class Revisions
{
    /// This app's own saves: the revision each was made from, and made.
    private readonly Dictionary<string, string> next = [];

    /// The revision that settings made from old are to be saved on: the
    /// saves this app made since are in them already.
    public string? Newest(string? old)
    {
        while (old is not null && next.TryGetValue(old, out var made)) old = made;
        return old;
    }

    public void Saved(string? from, string? made)
    {
        if (from is null || made is null || from == made) return;
        next[from] = made;
        // Never round in circles, should one come back.
        next.Remove(made);
    }
}

public static class SavedSettings
{
    /// These settings, from the helper, are sent as the helper saves it:
    /// it leaves out what is empty and what names a thing that is gone.
    public static bool Holds(this ClientConfig has, ClientConfig sent) => JsonNode.DeepEquals(Tidied(has, sent), Tidied(sent, sent));

    /// As config.Validate and validateProfiles in snake-core leave them,
    /// without what it makes of sent by itself: the exits of policies that
    /// have none, with the profiles these need.
    private static JsonNode? Tidied(ClientConfig config, ClientConfig sent)
    {
        var c = config.Copy();
        var made = sent.UseExits == true ? sent.Policies.Where(p => p.From is null && string.IsNullOrEmpty(p.Exit)).Select(p => p.Id).ToHashSet() : [];
        if (made.Count > 0)
        {
            foreach (var p in c.Policies.Where(p => made.Contains(p.Id)))
            {
                p.Exit = null;
                p.DropOlder();
            }
            c.Exits.RemoveAll(e => !sent.Exits.Exists(x => x.Id == e.Id));
            c.Profiles.RemoveAll(p => !sent.Profiles.Exists(x => x.Id == p.Id));
            c.DefaultProfile = null;
            foreach (var p in c.Profiles)
            {
                p.Routers = null;
                p.Extra?.Remove("beside");
                foreach (var id in made) p.Exits?.Remove(id);
            }
        }
        (c.Revision, c.ExitsKnown) = (null, null);
        var tunnels = c.Tunnels.Select(t => t.Id).ToHashSet();
        var routers = c.Routers.Select(r => r.Key).ToHashSet();
        var policies = c.Policies.Select(p => p.Id).ToHashSet();
        var folders = c.Folders.Select(f => f.Name).ToHashSet();
        var profiles = c.Profiles.Select(p => p.Id).ToHashSet();
        if (c.OtherDns is { } dns && !tunnels.Contains(dns)) c.OtherDns = null;
        c.Global?.Tunnels?.RemoveAll(t => !tunnels.Contains(t));
        foreach (var f in c.Folders)
        {
            f.Tunnels?.RemoveAll(t => !tunnels.Contains(t));
            if (f.Parent is { } parent && !folders.Contains(parent)) f.Parent = null;
        }
        foreach (var p in c.Policies)
        {
            // The helper writes the older settings of a policy by its exit.
            if (!string.IsNullOrEmpty(p.Exit)) p.DropOlder();
            p.Tunnels.RemoveAll(t => !tunnels.Contains(t));
            p.Tidy();
        }
        foreach (var e in c.Exits) e.Tunnels.RemoveAll(t => !tunnels.Contains(t));
        foreach (var r in c.Routers)
            if (r.Tunnel is { } t && !tunnels.Contains(t)) r.Tunnel = null;
        foreach (var p in c.Profiles)
        {
            p.Name = p.Name.Trim();
            p.Policies = p.Policies.Where(policies.Contains).Distinct().ToList();
            foreach (var gone in p.Exits?.Keys.Where(k => !policies.Contains(k)).ToList() ?? []) p.Exits!.Remove(gone);
            p.Routers = p.Routers?.Where(routers.Contains).Distinct().ToList();
        }
        if (c.DefaultProfile is { } first && !profiles.Contains(first)) c.DefaultProfile = null;
        if (c.ProfilePick is { } pick && !profiles.Contains(pick)) c.ProfilePick = null;
        c.ProfileSwitches = true;
        if (c.Mitm is { KeepBodies: 0 } m) m.KeepBodies = null;
        if (c.Mitm is { OnlyWatched: false } noted) noted.OnlyWatched = null;
        if (c.Mitm is { AcceptIncoming: false } asks) asks.AcceptIncoming = null;
        return Filled(JsonNode.Parse(Json.Write(c)));
    }

    /// Without what is empty; null: nothing is left.
    private static JsonNode? Filled(JsonNode? node)
    {
        switch (node)
        {
            case JsonObject o:
                var full = new JsonObject();
                foreach (var (name, value) in o)
                    if (Filled(value) is { } v) full[name] = v;
                return full.Count > 0 ? full : null;
            case JsonArray a:
                return a.Count > 0 ? new JsonArray([.. a.Select(x => Filled(x) ?? new JsonObject())]) : null;
            default:
                return node?.DeepClone();
        }
    }
}
