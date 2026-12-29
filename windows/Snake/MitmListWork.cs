using SnakeKit;

namespace Snake;

/// The looks at the addresses of the MITM rule lists, by hand and about once
/// a day while the app is open. The app downloads, not the helper, so it
/// follows the person's policies as any other connection does. UI thread only.
public sealed class MitmListWork(AppModel model)
{
    private static readonly string File = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Snake", "mitm-lists.json");
    private MitmListTimes? times;
    private bool round;

    /// The lists that are being looked at, and how the last look went.
    public HashSet<string> Working { get; } = [];
    public Dictionary<string, string> Said { get; } = [];

    private MitmListTimes Times
    {
        get
        {
            if (times is not null) return times;
            try { times = Json.Read<MitmListTimes>(System.IO.File.ReadAllText(File)); }
            catch (Exception) { }
            return times ??= new();
        }
    }

    /// Looks at what is due, while connections go by the policies: a look
    /// nobody asked for must not go past them. It costs little when nothing
    /// is due, so it can be called with each reading of the state.
    public async Task LookIfDue()
    {
        bool May() => model.Status is { } s && s.Routes() && s.Knows("mitm_lists");
        // Another computer looks for itself.
        if (round || model.Computer is not null || !model.Loaded || !May()) return;
        var due = Times.Due(model.Config.MitmLists, DateTimeOffset.Now);
        if (due.Count == 0) return;
        round = true;
        try
        {
            // One after another: none of them is urgent.
            foreach (var l in due)
                if (May() && await Look(l) is { } refused) await Ui.Tell(MainWindow.Main.Content.XamlRoot, model.NotSaved, refused);
        }
        catch (Exception) { }
        finally { round = false; }
    }

    /// Looks at one list's address. Returns why what it has was not saved.
    public async Task<string?> Look(MitmList list)
    {
        var name = list.Name;
        if (list.Source is not { } source || RuleListDownload.Address(source) is not { } url || !Working.Add(name)) return null;
        Said.Remove(name);
        model.Redraw();
        string? said, refused = null;
        var (answered, lost) = (true, false);
        try
        {
            var got = await model.Helper.ReadMitmListAsync(await RuleListDownload.From(url));
            // The settings as they are now, not as they were when it began.
            var c = model.Config.Copy();
            var how = c.OfferMitmList(name, source, got);
            // The row says that a new version waits.
            said = how == RuleListRefresh.OtherList ? Tr.T("Not refreshed: the list was changed meanwhile")
                : c.FindMitmList(name)?.Waiting is not null ? got.Note
                : c.FindMitmList(name)!.Lines.SequenceEqual(model.Config.FindMitmList(name)?.Lines ?? []) ? Tr.T("Nothing new") : got.Note ?? Tr.T("Refreshed");
            if (how == RuleListRefresh.Changed) refused = await model.Save(x => x.OfferMitmList(name, source, got));
            if (refused is not null) (said, lost) = (null, true); // what it has is not offered yet
            if (refused == AppModel.UndoneWithEarlier) refused = null; // that one's message already said so
        }
        catch (Exception e)
        {
            // Of a failure on the way it is asked again soon.
            answered = e is HelperException { NotRunning: false, Silent: false };
            said = Tr.F($"Not refreshed: {model.Said(e)}");
        }
        finally { Working.Remove(name); }
        if (said is not null && model.Config.FindMitmList(name) is not null) Said[name] = said;
        Times.Keep(model.Config.MitmLists);
        Times.Looked(source, answered && !lost, DateTimeOffset.Now);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(File)!);
            System.IO.File.WriteAllText(File, Json.Write(Times));
        }
        catch (Exception) { }
        model.Redraw();
        return refused;
    }
}
