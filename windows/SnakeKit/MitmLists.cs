using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnakeKit;

/// MITM rule lists: named lines for sites, as in a policy's MITM tab, that
/// several policies can use. One can follow a web address. What that has later
/// waits for the person's yes (Waiting), unless they accept all that comes in:
/// such a list decides whose traffic Snake opens, and what it changes in it.
public sealed class MitmList
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("description")] public string? Description { get; set; }
    /// The web address it came from.
    [JsonPropertyName("source")] public string? Source { get; set; }
    [JsonPropertyName("lines")] public List<string> Lines { get; set => field = value ?? []; } = [];
    /// What the address has now, when that is something else.
    [JsonPropertyName("waiting")] public MitmUpdate? Waiting { get; set; }
    /// The mark of what the person did not want: it is not offered again.
    [JsonPropertyName("skipped")] public string? Skipped { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// Its rules: comments do not count.
    [JsonIgnore] public int Count => Lines.Count(l => !l.StartsWith('#'));
    [JsonIgnore] public bool TooLongToEdit => Lines.Count > RuleLists.EditMax;
    [JsonIgnore] public string Text => string.Join("\n", Lines);
    /// Where it came from, short: the site of its address.
    [JsonIgnore] public string? Site => RuleListDownload.Address(Source)?.Host;
    [JsonIgnore] public string ShownName => MitmLists.Shown(Name);

    /// Has a new version wait for the person's yes: not when it is the one
    /// in use, or was turned down (config.MITMList.Offer in snake-core).
    public void Offer(MitmUpdate found)
    {
        Waiting = null;
        if (found.Lines.SequenceEqual(Lines)) Skipped = null;
        else if (found.Mark != Skipped) Waiting = found;
    }

    /// The person's yes to what waits, or their no.
    public void Answer(bool yes)
    {
        if (Waiting is not { } found) return;
        if (yes) (Lines, Skipped) = (found.Lines, null);
        else Skipped = found.Mark;
        Waiting = null;
    }
}

/// A version of a list that waits. Mark tells it apart from others; the
/// helper makes it.
public sealed class MitmUpdate
{
    [JsonPropertyName("lines")] public List<string> Lines { get; set => field = value ?? []; } = [];
    [JsonPropertyName("mark")] public string Mark { get; set; } = "";
}

/// How two versions of a list differ.
public sealed class MitmChanges
{
    public List<string> Added { get; }
    public List<string> Removed { get; }

    /// What stays is in another order, or there more or less often. The first
    /// line that fits counts, so this matters too.
    public bool Reordered { get; }

    public MitmChanges(List<string> from, List<string> to)
    {
        HashSet<string> was = [.. from], now = [.. to];
        Added = to.FindAll(l => !was.Contains(l));
        Removed = from.FindAll(l => !now.Contains(l));
        Reordered = !from.Where(now.Contains).SequenceEqual(to.Where(was.Contains));
    }

    /// Sites that were left alone and no longer are.
    public int Opened => Removed.Count(l => l.StartsWith('!'));
}

/// What the helper read from a text (config.ReadMITM).
public sealed class MitmListImport
{
    [JsonPropertyName("list")] public MitmList List { get; set => field = value ?? new(); } = new();
    [JsonPropertyName("mark")] public string Mark { get; set; } = "";
    [JsonPropertyName("left_out")] public List<RuleListImport.LeftOutLine> LeftOut { get; set => field = value ?? []; } = [];
    [JsonPropertyName("left_out_count")] public int LeftOutCount { get; set; }

    /// What was left out, for the person: null when nothing was.
    [JsonIgnore] public string? Note => new RuleListImport { LeftOut = LeftOut, LeftOutCount = LeftOutCount }.Note;

    /// A new list from an address, the one the person typed and not one that
    /// the text names, or from a file (null).
    public MitmList ToList(string name, string? source)
    {
        if (List.Name.Length == 0) List.Name = name;
        List.Source = source;
        return List;
    }
}

public static class MitmLists
{
    /// A list's name for the screen: other devices may have written it.
    public static string Shown(string name) => (name.Length > 100 ? name[..100] : name).ControlsShown();

    public static MitmList? FindMitmList(this ClientConfig c, string name) => c.MitmLists.Find(l => l.Name == name);

    /// The lines of the lists with these names: they count behind a policy's own.
    public static IEnumerable<string> MitmListLines(this ClientConfig c, IEnumerable<string> names) => names.SelectMany(n => c.FindMitmList(n)?.Lines ?? []);

    /// The policies that use a MITM rule list.
    public static List<Policy> PoliciesWithMitmList(this ClientConfig c, string list) => c.Policies.FindAll(p => p.MitmLists.Contains(list));

    /// The lists whose new version waits for a yes.
    public static List<string> UpdatesWaiting(this ClientConfig c) => [.. c.MitmLists.Where(l => l.Waiting is not null).Select(l => l.Name)];

    /// Saves a list in the place of the one named old (null: as a new one);
    /// the policies follow a new name. Returns why it cannot be, and then
    /// changes nothing.
    public static string? SaveMitmList(this ClientConfig c, MitmList list, string? old)
    {
        var name = list.Name.Trim();
        var source = list.Source?.Trim();
        if (name.Length == 0) return Tr.T("The list needs a name.");
        if (!string.IsNullOrEmpty(source) && RuleListDownload.Address(source) is null) return Tr.T("The web address must start with https://.");
        if (name != old && c.FindMitmList(name) is not null) return Tr.F($"There is a rule list named \u201c{name}\u201d already.");
        (list.Name, list.Source, list.Waiting, list.Skipped) = (name, string.IsNullOrEmpty(source) ? null : source, null, null);
        var at = old is null ? -1 : c.MitmLists.FindIndex(l => l.Name == old);
        if (at < 0)
        {
            c.MitmLists.Add(list);
            return null;
        }
        // What waits, and what was turned down, is about the address.
        var was = c.MitmLists[at];
        if (list.Source == was.Source)
        {
            list.Skipped = was.Skipped;
            if (was.Waiting is { } waits) list.Offer(waits);
        }
        c.MitmLists[at] = list;
        if (old != name)
            foreach (var user in c.PoliciesWithMitmList(old!)) user.MitmLists = user.MitmLists.ConvertAll(l => l == old ? name : l);
        return null;
    }

    /// Offers what was downloaded from the address of a list, or uses it at
    /// once where the person said so for all that comes in. Not while an
    /// earlier version waits: that one is still theirs to look at.
    public static RuleListRefresh OfferMitmList(this ClientConfig c, string name, string source, MitmListImport got)
    {
        if (c.FindMitmList(name) is not { } l || l.Source != source) return RuleListRefresh.OtherList;
        var was = Json.Write(l);
        var (waited, no) = (l.Waiting is not null, l.Skipped);
        l.Offer(new MitmUpdate { Lines = [.. got.List.Lines], Mark = got.Mark });
        if (c.Mitm?.AcceptIncoming == true)
        {
            if (!waited) l.Answer(true);
            // What was turned down would come back without a question.
            l.Skipped ??= no;
        }
        return Json.Write(l) == was ? RuleListRefresh.Same : RuleListRefresh.Changed;
    }

    /// The person's yes or no to the version mark of a list. false: that one
    /// no longer waits, so nothing was changed.
    public static bool AnswerMitmList(this ClientConfig c, string name, string mark, bool yes)
    {
        if (c.FindMitmList(name) is not { Waiting: { } waits } l || waits.Mark != mark) return false;
        l.Answer(yes);
        return true;
    }

    /// Takes a list away. One a policy uses stays (false): it may say which
    /// sites are left alone.
    public static bool RemoveMitmList(this ClientConfig c, string name)
    {
        if (c.PoliciesWithMitmList(name).Count > 0) return false;
        c.MitmLists.RemoveAll(l => l.Name == name);
        return true;
    }

    /// Connections go by the policies now.
    public static bool Routes(this HelperStatus s) => s.Stopped != true && s.Paused is null;
}

/// When the lists' addresses were last looked at, by address. It is kept on
/// this computer and not in the settings: each device looks for itself.
public sealed class MitmListTimes
{
    public sealed class Look
    {
        [JsonPropertyName("next")] public DateTimeOffset Next { get; set; }
        /// Looks in a row that did not reach the address.
        [JsonPropertyName("failed")] public int Failed { get; set; }
    }

    [JsonPropertyName("looks")] public Dictionary<string, Look> Looks { get; set => field = value ?? []; } = [];

    public static readonly TimeSpan Pause = TimeSpan.FromDays(1);
    /// After a look that did not reach the address; twice as long each time.
    public static readonly TimeSpan Again = TimeSpan.FromHours(1);

    /// The lists to look at now. A time further away than the pause is from
    /// a clock that was wrong.
    public List<MitmList> Due(IEnumerable<MitmList> lists, DateTimeOffset now) =>
        [.. lists.Where(l => RuleListDownload.Address(l.Source) is not null && (Looks.GetValueOrDefault(l.Source!) is not { } at || at.Next <= now || at.Next > now + Pause))];

    /// answered: the address said something, also when it was nothing of use.
    public void Looked(string source, bool answered, DateTimeOffset now)
    {
        var failed = answered ? 0 : Math.Clamp((Looks.GetValueOrDefault(source)?.Failed ?? 0) + 1, 1, 10);
        var wait = answered ? Pause : Again * (1 << (failed - 1));
        Looks[source] = new Look { Next = now + (wait < Pause ? wait : Pause), Failed = failed };
    }

    /// Forgets the addresses that are gone.
    public void Keep(IEnumerable<MitmList> lists)
    {
        HashSet<string?> used = [.. lists.Select(l => l.Source)];
        foreach (var gone in Looks.Keys.Where(k => !used.Contains(k)).ToList()) Looks.Remove(gone);
    }
}

public partial interface IHelperApi
{
    /// Reads the text of a MITM rule list. Nothing is saved.
    Task<MitmListImport> ReadMitmListAsync(string text, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    public Task<MitmListImport> ReadMitmListAsync(string text, CancellationToken ct = default) =>
        Known(Call<MitmListImport>(HttpMethod.Post, "/v1/mitm/lists/read", Json.Write(new { text }), 60, ct), OlderLists);
}
