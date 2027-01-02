namespace SnakeKit;

/// A new list in its editor. There are two kinds: rules for sites, and, from
/// before version 2.1, rules for the MITM tab. The page shows them together,
/// and a new list can change from one to the other.
/// - Rules, Mitm: the same text, read as each kind. null: not read as that one.
/// - IsMitm: the kind that it is now.
/// - Typed: something was typed before it changed its kind.
/// - WasRead: the rules for sites are what a reader made of a text. It leaves
///   out lines that mean something in the MITM tab, such as a site to leave
///   alone: only the reader for that tab may make MITM rules of the text.
/// - Refused: why that reader did not take the text.
public sealed record OpenList(OpenList.Of<RuleList>? Rules = null, OpenList.Of<MitmList>? Mitm = null, bool IsMitm = false, bool Typed = false, bool WasRead = false, Exception? Refused = null)
{
    /// A list, and what was left out when it was read.
    public sealed record Of<T>(T List, string? Note = null);

    /// What the editor starts with.
    public Of<RuleList> AsRules => Rules ?? new(new());
    public Of<MitmList> AsMitm => Mitm ?? new(new());

    private static string Plain(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd('\n');

    /// Why it cannot become a list of the other kind. text: as for Changed.
    /// said: an error in the person's words.
    public string? Problem(string? text, Func<Exception, string> said)
    {
        if (IsMitm || !WasRead) return null;
        if (text is not null && Plain(text) != Plain(AsRules.List.Text()) || Mitm is null && Refused is null)
            return Tr.T("This list was read as rules for sites, and then changed. Read it again to use it in the MITM tab.");
        return Refused is null ? null : Tr.F($"This cannot be a list for the MITM tab: {said(Refused)}");
    }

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
            (list.Name, list.Source, list.Description) = (name, source, AsMitm.List.Description);
            return this with { Rules = new(list, read.Note), Mitm = same ? Mitm : null, IsMitm = false, Typed = typed, WasRead = WasRead && same && Rules is not null };
        }
        else
        {
            var read = same && Mitm is not null ? Mitm : new(new() { Lines = Interception.Lines(now) });
            var list = Json.Read<MitmList>(Json.Write(read.List));
            (list.Name, list.Source, list.Description) = (name, source, AsRules.List.Description);
            return this with { Rules = same ? Rules : null, Mitm = new(list, read.Note), IsMitm = true, Typed = typed };
        }
    }

    /// Reads the text of a new list, whichever kind it is. Nothing is saved.
    /// readMitm null: lists for the MITM tab cannot be saved.
    public static async Task<OpenList> Read(string text, string name, string? source, Func<string, Task<RuleListImport>> readRules, Func<string, Task<MitmListImport>>? readMitm)
    {
        RuleListImport? sites = null;
        Exception? refused = null, noTab = null;
        try { sites = await readRules(text); }
        catch (Exception e) when (readMitm is not null && !Hiss.Is(text)) { refused = e; }
        var left = sites?.LeftOutCount ?? int.MaxValue;
        MitmListImport? tab = null;
        // In version 2 it says itself what it is.
        if (readMitm is not null && !Hiss.Is(text))
        {
            try { tab = await readMitm(text); }
            catch (Exception e) when (sites is not null) { noTab = e; }
            catch (Exception) { System.Runtime.ExceptionServices.ExceptionDispatchInfo.Throw(refused!); }
        }
        return new(sites is null ? null : new(sites.ToList(name, source), sites.Note), tab is null ? null : new(tab.ToList(name, source), tab.Note), tab is not null && tab.LeftOutCount < left,
            WasRead: true, Refused: noTab);
    }
}
