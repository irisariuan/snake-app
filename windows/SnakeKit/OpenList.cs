namespace SnakeKit;

/// A new list in its editor. There are two kinds: rules for sites, and, from
/// before version 2.1, rules for the MITM tab. The page shows them together,
/// and a new list can change from one to the other.
/// - Rules, Mitm: the same text, read as each kind. null: not read as that one.
/// - IsMitm: the kind that it is now.
/// - Typed: something was typed before it changed its kind.
public sealed record OpenList(OpenList.Of<RuleList>? Rules = null, OpenList.Of<MitmList>? Mitm = null, bool IsMitm = false, bool Typed = false)
{
    /// A list, and what was left out when it was read.
    public sealed record Of<T>(T List, string? Note = null);

    /// What the editor starts with.
    public Of<RuleList> AsRules => Rules ?? new(new());
    public Of<MitmList> AsMitm => Mitm ?? new(new());

    private static string Plain(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd('\n');

    /// The same as a list of the other kind, with what was typed so far.
    /// text: the rules in the editor; null: too many to edit, so they are as
    /// they were read.
    public OpenList Changed(string name, string source, string? text)
    {
        var (was, wasName, wasSource) = IsMitm ? (AsMitm.List.Text, AsMitm.List.Name, AsMitm.List.Source) : (AsRules.List.Text(), AsRules.List.Name, AsRules.List.Source);
        var now = Plain(text ?? was);
        // Once something was typed, what was read is no longer the same text.
        var same = text is null || now == Plain(was);
        var typed = Typed || !same || name != wasName || source != (wasSource ?? "");
        if (IsMitm)
        {
            // As they are, also those that are no rules for sites: the editor says which.
            var read = same && Rules is not null ? Rules : new(new() { Domains = now.Length == 0 ? [] : [.. now.Split('\n')] });
            var list = Json.Read<RuleList>(Json.Write(read.List));
            (list.Name, list.Source) = (name, source);
            return new(new(list, read.Note), same ? Mitm : null, false, typed);
        }
        else
        {
            var read = same && Mitm is not null ? Mitm : new(new() { Lines = Interception.Lines(now) });
            var list = Json.Read<MitmList>(Json.Write(read.List));
            (list.Name, list.Source) = (name, source);
            return new(same ? Rules : null, new(list, read.Note), true, typed);
        }
    }

    /// Reads the text of a new list, whichever kind it is. Nothing is saved.
    /// readMitm null: lists for the MITM tab cannot be saved.
    public static async Task<OpenList> Read(string text, string name, string? source, Func<string, Task<RuleListImport>> readRules, Func<string, Task<MitmListImport>>? readMitm)
    {
        RuleListImport? sites = null;
        Exception? refused = null;
        try { sites = await readRules(text); }
        catch (Exception e) when (readMitm is not null && !Hiss.Is(text)) { refused = e; }
        var left = sites?.LeftOutCount ?? int.MaxValue;
        MitmListImport? tab = null;
        // Else all of it is rules for sites, or it says itself what it is.
        if (readMitm is not null && left > 0 && !Hiss.Is(text))
        {
            try { tab = await readMitm(text); }
            catch (Exception) when (sites is not null) { }
            catch (Exception) { System.Runtime.ExceptionServices.ExceptionDispatchInfo.Throw(refused!); }
        }
        return new(sites is null ? null : new(sites.ToList(name, source), sites.Note), tab is null ? null : new(tab.ToList(name, source), tab.Note), tab is not null && tab.LeftOutCount < left);
    }
}
