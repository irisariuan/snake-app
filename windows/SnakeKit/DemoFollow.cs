namespace SnakeKit;

/// The sample router lets the computer follow it a few seconds after it asks.
public sealed partial class DemoHelper
{
    private sealed class Followed(string name, DateTimeOffset asked)
    {
        public string Name { get; } = name;
        public DateTimeOffset Asked { get; } = asked;
        public int? Profile { get; set; }
        public Dictionary<string, string> Choices { get; set; } = [];
        /// The router's policies that the person made their own, by its numbers.
        public SortedDictionary<int, Policy> Own { get; } = [];
    }

    private readonly Dictionary<string, Followed> follows = [];
    private bool sampled;

    /// For pictures: SNAKE_OPEN=follow-on, followed, followed-list and
    /// followed-own have the first router followed from the start, =follow-waiting only asked it.
    private void SampleFollow()
    {
        if (sampled) return;
        sampled = true;
        var open = Environment.GetEnvironmentVariable("SNAKE_OPEN")?.Split(':')[0];
        if (open is "follow-on" or "follow-waiting" or "followed" or "followed-list" or "followed-own")
            follows[RouterKey] = new Followed("LAPTOP", open == "follow-waiting" ? DateTimeOffset.MaxValue : DateTimeOffset.MinValue);
    }

    /// Adds the router's policies once its owner decided.
    private List<FollowStatus> Follows()
    {
        SampleFollow();
        foreach (var (key, f) in follows)
            if (f.Profile is null && f.Asked != DateTimeOffset.MaxValue && f.Asked < DateTimeOffset.Now.AddSeconds(-4)) Allowed(key, f);
        return follows.Select(e => new FollowStatus
        {
            Router = e.Key, Profile = e.Value.Profile, State = e.Value.Profile is null ? FollowStatus.Waiting : FollowStatus.Ok,
            MayEdit = e.Value.Profile is null ? null : true,
            Checked = e.Value.Profile is null ? null : new DateTimeOffset(2026, 12, 12, 9, 40, 0, TimeSpan.Zero),
            Changed = e.Value.Profile is null ? null : new DateTimeOffset(2026, 12, 11, 18, 5, 0, TimeSpan.Zero),
        }).ToList();
    }

    private void Allowed(string key, Followed f)
    {
        cfg.RuleLists.RemoveAll(l => l.From?.Router == key);
        var list = new RuleList { Name = "Router's Video Sites", Domains = ["**.video.example"], From = new Origin { Router = key, Name = "Video Sites" } };
        cfg.RuleLists.Add(list);
        if (cfg.Extension("after-work") is null) cfg.Extensions.Add(new ExtensionCode { Name = "after-work", Code = AfterWork, From = new Origin { Router = key, Name = "after-work" } });
        // As the core sets it: every option.
        Policy New(int id, string name) => new()
        {
            Id = cfg.NextPolicyId(), Name = name, Enabled = false, KillSwitch = true, Folder = "Flat", From = new Origin { Router = key, Id = id },
            Leak = new Leak { DnsServer = Words.DnsAnnounced, BlockDot = true, BlockDoh = true, BlockQuic = false, Ipv6 = Words.Ipv6Tunnel, OwnDot = true, OwnDoh = true, WebRtc = true },
            AtRouters = new() { [key] = new Place { Action = Words.RouterDecides } },
        };
        var tokyo = New(4, "Tokyo Apps");
        (tokyo.Domains, tokyo.Tunnels, tokyo.Lists) = (["news.example", "shop.example", "extension:after-work"], ["tokyo"], [list.Name]);
        cfg.Policies.Add(tokyo);
        var work = New(6, "Work");
        (work.Domains, work.Kind, work.Via, work.ViaFallback) = (["intranet.example"], PolicyKind.Via, key, Words.FallbackBlock);
        cfg.Policies.Add(work);
        cfg.Folders.RemoveAll(x => x.Name == "Flat");
        cfg.Folders.Add(new Folder { Name = "Flat", From = new Origin { Router = key } });
        f.Profile = cfg.NextProfileId();
        cfg.Profiles.Add(new Profile { Id = f.Profile.Value, Name = cfg.RouterName(key), Policies = [tokyo.Id, work.Id], From = new Origin { Router = key } });
        revision++;
    }

    public Task<FollowInfo> FollowingAsync(CancellationToken ct = default)
    {
        Follows();
        return Task.FromResult(new FollowInfo
        {
            Name = follows.Values.FirstOrDefault()?.Name ?? "LAPTOP", Code = "4F7K-92QD",
            Follows = follows.Select(e => e.Value.Profile is null ? new FollowDetail { Router = e.Key } : new FollowDetail
            {
                Router = e.Key, Others = 2,
                Tunnels = new[] { ("wgc1", "Tokyo"), ("wgc2", "Company") }.Select(t =>
                {
                    var choice = e.Value.Choices.GetValueOrDefault(t.Item1, "");
                    return new FollowDetail.Tunnel { Id = t.Item1, Name = t.Item2, Choice = choice, Now = choice.Length > 0 ? choice : cfg.Tunnels.Find(x => x.Name == t.Item2)?.Id ?? FollowDetail.Via };
                }).ToList(),
                Policies = cfg.PoliciesFrom(e.Key).Where(p => p.Tunnels.Count == 0).Select(p => new FollowDetail.PolicyNotes
                {
                    Id = p.Id, KillForced = true, Notes = ["None of its tunnels is on this device: away from the router, its connections go through the router."],
                }).ToList(),
                Own = e.Value.Own.Select(o => new FollowDetail.OwnPolicy { Id = o.Key, Name = o.Value.Name }).ToList(),
            }).ToList(),
        });
    }

    public Task<HelperStatus> FollowAsync(string router, string name, CancellationToken ct = default)
    {
        follows[router] = new Followed(name, DateTimeOffset.Now) { Profile = follows.GetValueOrDefault(router)?.Profile };
        return StatusAsync(ct);
    }

    public Task<HelperStatus> StopFollowingAsync(string router, bool remove, CancellationToken ct = default)
    {
        follows.Remove(router);
        cfg.StopFollowing(router, remove);
        revision++;
        return StatusAsync(ct);
    }

    public Task<HelperStatus> FollowTunnelsAsync(string router, Dictionary<string, string> tunnels, CancellationToken ct = default)
    {
        if (follows.GetValueOrDefault(router) is { } f) f.Choices = tunnels;
        return StatusAsync(ct);
    }

    public Task<HelperStatus> MakeOwnAsync(int id, bool keep, CancellationToken ct = default)
    {
        if (cfg.Policies.Find(p => p.Id == id) is not { From: { } from } p) throw new HelperException("this device does not follow that router");
        if (!keep && follows.GetValueOrDefault(from.Router) is { } f) f.Own[from.Id ?? 0] = p.Copy();
        cfg.MakeOwn(id, keep);
        revision++;
        return StatusAsync(ct);
    }

    public Task<HelperStatus> BringBackAsync(string router, int id, CancellationToken ct = default)
    {
        if (follows.GetValueOrDefault(router) is { } f && f.Own.Remove(id, out var p))
        {
            p.Id = cfg.NextPolicyId();
            cfg.Policies.Add(p);
            cfg.Profiles.Find(x => x.Id == f.Profile)?.Policies.Add(p.Id);
            revision++;
        }
        return StatusAsync(ct);
    }

    public Task<HelperStatus> EditFollowedAsync(Policy was, Policy policy, CancellationToken ct = default)
    {
        if (cfg.Policies.Find(p => p.Id == policy.Id && p.From is not null) is not { } has) throw new HelperException("the router does not have this policy any more");
        if (!has.SameOnRouter(was)) throw new HelperException("the policy was changed on the router meanwhile: look at it again and redo the change");
        cfg.PutFollowed(policy);
        revision++;
        return StatusAsync(ct);
    }
}
