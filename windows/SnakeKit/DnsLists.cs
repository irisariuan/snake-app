using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// The lists behind "refuse DNS over HTTPS" and the names that turn encrypted
/// DNS off, for the whole computer (config.DNSLists in snake-core). A list
/// that is null is the built-in one, which grows with new versions of Snake;
/// an empty one has nothing. An entry a line; one that starts with # is a
/// comment, or switched off.
public sealed class DnsLists
{
    [JsonPropertyName("doh_domains")] public List<string>? Names { get; set; }
    [JsonPropertyName("doh_addresses")] public List<string>? Addresses { get; set; }
    [JsonPropertyName("canary_domains")] public List<string>? Canary { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsEmpty => Names is null && Addresses is null && Canary is null && Extra is null;

    /// One of the three.
    public enum Kind { Names, Addresses, Canary }

    public static readonly Kind[] Kinds = [Kind.Names, Kind.Addresses, Kind.Canary];

    [JsonIgnore]
    public List<string>? this[Kind k]
    {
        get => k switch { Kind.Names => Names, Kind.Addresses => Addresses, _ => Canary };
        set
        {
            if (k == Kind.Names) Names = value;
            else if (k == Kind.Addresses) Addresses = value;
            else Canary = value;
        }
    }

    /// The person's own names that turn encrypted DNS off, null: the built-in ones.
    [JsonIgnore] public List<string>? OwnCanary => Canary?.Where(x => !x.StartsWith('#')).ToList();

    /// Puts what the helper made of `changed` in the settings. The other lists
    /// stay as they are there, also when they were changed elsewhere meanwhile.
    public static void Put(DnsLists made, DnsLists changed, ClientConfig c)
    {
        var l = c.DnsLists ?? new DnsLists();
        foreach (var k in Kinds)
            if (changed[k] is not null) l[k] = made[k];
        c.DnsLists = l.IsEmpty ? null : l;
    }
}

/// The lists in an editor, as text.
public sealed class DnsListsDraft
{
    private readonly Dictionary<DnsLists.Kind, string> texts = [], opened = [], preset = [];

    public DnsListsDraft(DnsLists? saved, DnsLists builtIn)
    {
        foreach (var k in DnsLists.Kinds)
        {
            preset[k] = string.Join("\n", builtIn[k] ?? []);
            texts[k] = opened[k] = saved?[k] is { } mine ? string.Join("\n", mine) : preset[k];
        }
    }

    public string this[DnsLists.Kind k]
    {
        get => texts[k];
        // A box of the system ends its lines with \r, or \v for Shift+Enter.
        set => texts[k] = value.Replace("\r\n", "\n").Replace('\r', '\n').Replace('\v', '\n');
    }

    public string Preset(DnsLists.Kind k) => preset[k];

    public bool IsPreset(DnsLists.Kind k) => texts[k] == preset[k];

    /// How many entries count.
    public int Count(DnsLists.Kind k) => Lines(k).Count(l => !l.StartsWith('#'));

    /// The lists that were changed here, for the helper to check.
    public DnsLists Changed()
    {
        var l = new DnsLists();
        foreach (var k in DnsLists.Kinds)
            if (texts[k] != opened[k]) l[k] = Lines(k);
        return l;
    }

    private List<string> Lines(DnsLists.Kind k) => [.. texts[k].Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)];
}

public partial interface IHelperApi
{
    /// The built-in lists.
    Task<DnsLists> PresetDnsListsAsync(CancellationToken ct = default);

    /// The lists as the settings keep them: checked, and without those that
    /// are the built-in ones. Nothing is saved.
    Task<DnsLists> CheckDnsListsAsync(DnsLists lists, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<DnsLists> PresetDnsListsAsync(CancellationToken ct = default) =>
        Known(Call<DnsLists>(HttpMethod.Get, "/v1/dns/lists", null, 15, ct), OlderDnsLists);

    public Task<DnsLists> CheckDnsListsAsync(DnsLists lists, CancellationToken ct = default) =>
        Known(Call<DnsLists>(HttpMethod.Post, "/v1/dns/lists", Json.Write(lists), 15, ct), OlderDnsLists);

    private static string OlderDnsLists => Tr.T("The Snake that runs the policies is older and would not keep this. Update it first.");
}

public sealed partial class DemoHelper
{
    public Task<DnsLists> PresetDnsListsAsync(CancellationToken ct = default) => Task.FromResult(new DnsLists
    {
        Names = ["# Google", "dns.google", "# Cloudflare", "cloudflare-dns.com", "one.one.one.one"],
        Addresses = ["8.8.8.8", "8.8.4.4", "1.1.1.1", "1.0.0.1"],
        Canary = ["use-application-dns.net", "mask.icloud.com", "mask-h2.icloud.com", "mask-api.icloud.com"],
    });

    public Task<DnsLists> CheckDnsListsAsync(DnsLists lists, CancellationToken ct = default) => Task.FromResult(lists);
}
