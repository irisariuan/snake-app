namespace SnakeKit;

/// One row of the policy list: a folder's header or a policy.
public readonly record struct ListRow(string? Folder, int Policy)
{
    public static ListRow OfFolder(string name) => new(name, 0);
    public static ListRow OfPolicy(int id) => new(null, id);
    public bool IsFolder => Folder is not null;
}

/// The policy list as a tree: folders can be in folders (folder.parent),
/// a folder with no policies at any depth is placed by folder.at (how
/// many policies come before it). The same rules as the Mac app's
/// PolicyList.swift, so both apps write the same order.
public static class PolicyList
{
    /// The folder named name and the folders it is in, innermost first.
    /// A loop or a missing folder ends the chain.
    public static List<Folder> FolderChain(this ClientConfig c, string? name)
    {
        var chain = new List<Folder>();
        var seen = new HashSet<string>();
        while (!string.IsNullOrEmpty(name) && seen.Add(name) && c.Folders.FirstOrDefault(f => f.Name == name) is { } f)
        {
            chain.Add(f);
            name = f.Parent;
        }
        return chain;
    }

    /// The folder a row is in (null: the top level).
    public static string? ParentOf(this ClientConfig c, ListRow row)
    {
        if (!row.IsFolder)
        {
            var f = c.Policies.FirstOrDefault(p => p.Id == row.Policy)?.Folder;
            return !string.IsNullOrEmpty(f) && c.Folders.Any(x => x.Name == f) ? f : null;
        }
        var parent = c.Folders.FirstOrDefault(x => x.Name == row.Folder)?.Parent;
        return !string.IsNullOrEmpty(parent) && parent != row.Folder && c.Folders.Any(x => x.Name == parent) ? parent : null;
    }

    /// True when folder is ancestor or inside it, at any depth.
    public static bool IsIn(this ClientConfig c, string? folder, string ancestor) =>
        c.FolderChain(folder).Any(f => f.Name == ancestor);

    /// True when a row is inside the folder name, at any depth.
    private static bool IsInside(ClientConfig c, ListRow row, string name) =>
        row.IsFolder ? row.Folder != name && c.IsIn(row.Folder, name) : c.IsIn(c.ParentOf(row), name);

    /// How deep a row sits (0: the top level).
    public static int Depth(this ClientConfig c, ListRow row) => c.ParentOf(row) is { } p ? c.FolderChain(p).Count : 0;

    /// Every row in list order: each folder's header before what is in it.
    /// In one folder, a policy sorts by its place in the list, a folder by
    /// its first policy (at any depth) or, empty, by at; a folder goes
    /// before a policy at the same place.
    public static List<ListRow> TreeSequence(this ClientConfig c)
    {
        var index = new Dictionary<int, int>();
        for (var i = 0; i < c.Policies.Count; i++) index.TryAdd(c.Policies[i].Id, i);
        var first = new Dictionary<string, int>();
        for (var i = 0; i < c.Policies.Count; i++)
            foreach (var f in c.FolderChain(c.Policies[i].Folder)) first.TryAdd(f.Name, i);
        var order = new Dictionary<string, int>();
        for (var i = 0; i < c.Folders.Count; i++) order.TryAdd(c.Folders[i].Name, i);
        (int, int, int) Key(ListRow r)
        {
            if (!r.IsFolder) return (index.GetValueOrDefault(r.Policy), 1, 0);
            var at = first.TryGetValue(r.Folder!, out var a) ? a : c.Folders.FirstOrDefault(f => f.Name == r.Folder)?.At ?? c.Policies.Count;
            return (Math.Clamp(at, 0, c.Policies.Count), 0, order.GetValueOrDefault(r.Folder!));
        }
        var children = new Dictionary<string, List<ListRow>>();
        void Add(string parent, ListRow r)
        {
            if (!children.TryGetValue(parent, out var l)) children[parent] = l = [];
            l.Add(r);
        }
        foreach (var p in c.Policies) Add(c.ParentOf(ListRow.OfPolicy(p.Id)) ?? "", ListRow.OfPolicy(p.Id));
        var seen = new HashSet<string>();
        foreach (var f in c.Folders)
        {
            if (!seen.Add(f.Name)) continue;
            // A folder in a loop of folders shows at the top level.
            var p = c.ParentOf(ListRow.OfFolder(f.Name));
            var looped = p is not null && c.IsIn(p, f.Name);
            Add(looped ? "" : p ?? "", ListRow.OfFolder(f.Name));
        }
        var outRows = new List<ListRow>();
        var visited = new HashSet<string>();
        void Walk(string parent)
        {
            if (!children.TryGetValue(parent, out var l)) return;
            foreach (var r in l.OrderBy(Key))
            {
                outRows.Add(r);
                if (r.IsFolder && visited.Add(r.Folder!)) Walk(r.Folder!);
            }
        }
        Walk("");
        return outRows;
    }

    /// The rows inside a folder, directly (not deeper), in list order.
    public static List<ListRow> ChildrenOf(this ClientConfig c, string? folder) =>
        c.TreeSequence().Where(r => c.ParentOf(r) == folder).ToList();

    /// Takes a full list order: the policies follow it, empty folders get
    /// their at, the folders are kept in the order their headers show.
    public static void Apply(this ClientConfig c, List<ListRow> rows)
    {
        var byId = new Dictionary<int, Policy>();
        foreach (var p in c.Policies) byId.TryAdd(p.Id, p);
        var policies = new List<Policy>();
        var placed = new Dictionary<string, int>();
        foreach (var r in rows)
        {
            if (r.IsFolder) placed[r.Folder!] = policies.Count;
            else if (byId.Remove(r.Policy, out var p)) policies.Add(p);
        }
        policies.AddRange(c.Policies.Where(p => byId.ContainsKey(p.Id)));
        c.Policies = policies;
        var hasPolicies = new HashSet<string>();
        foreach (var p in c.Policies) foreach (var f in c.FolderChain(p.Folder)) hasPolicies.Add(f.Name);
        var rank = new Dictionary<string, int>();
        for (var i = 0; i < rows.Count; i++) if (rows[i].IsFolder) rank.TryAdd(rows[i].Folder!, i);
        foreach (var f in c.Folders)
        {
            int? at = hasPolicies.Contains(f.Name) ? null : placed.TryGetValue(f.Name, out var a) ? a : null;
            // null for none and for the end (the default).
            f.At = at == c.Policies.Count ? null : at;
        }
        c.Folders = c.Folders.Select((f, i) => (f, i)).OrderBy(x => rank.GetValueOrDefault(x.f.Name, int.MaxValue)).ThenBy(x => x.i).Select(x => x.f).ToList();
    }

    /// The rows from a row to the end of what is in it (a folder: its header
    /// and everything inside at any depth).
    private static (int start, int end) Block(ClientConfig c, List<ListRow> seq, ListRow row)
    {
        var start = seq.IndexOf(row);
        if (start < 0) return (-1, -1);
        var end = start + 1;
        if (row.IsFolder) while (end < seq.Count && IsInside(c, seq[end], row.Folder!)) end++;
        return (start, end);
    }

    private static void SetParent(ClientConfig c, ListRow row, string? parent)
    {
        if (row.IsFolder)
        {
            if (c.Folders.FirstOrDefault(f => f.Name == row.Folder) is { } f) f.Parent = parent;
        }
        else if (c.Policies.FirstOrDefault(p => p.Id == row.Policy) is { } p) p.Folder = parent;
    }

    /// Where Step(row, by) would put a row, or null when it cannot move.
    /// The arrows walk a row through the tree one place at a time:
    /// - past the row next to it in the same folder (a policy, or a
    ///   collapsed folder with all in it);
    /// - into the open folder next to it (at its near end);
    /// - out of its folder at the folder's edge (just past the folder).
    /// A folder moves with all that is in it and never into itself.
    private static (string? into, Func<List<ListRow>, int> at)? Plan(ClientConfig c, ListRow row, int by, Func<string, bool>? collapsed)
    {
        var parent = c.ParentOf(row);
        var siblings = c.ChildrenOf(parent);
        var i = siblings.IndexOf(row);
        if (i < 0) return null;
        var j = i + by;
        if (j < 0 || j >= siblings.Count)
        {
            // At the folder's edge: out, just before or after the folder.
            if (parent is null) return null;
            var up = c.ParentOf(ListRow.OfFolder(parent));
            var folderRow = ListRow.OfFolder(parent);
            return (up, rest => by < 0 ? rest.IndexOf(folderRow) : Block(c, rest, folderRow).end);
        }
        var next = siblings[j];
        if (next.IsFolder && collapsed?.Invoke(next.Folder!) != true && !(row.IsFolder && c.IsIn(next.Folder, row.Folder!)))
        {
            // Into the open folder next to it: first going down, last going up.
            return (next.Folder, rest => by > 0 ? rest.IndexOf(next) + 1 : Block(c, rest, next).end);
        }
        // Past the neighbour (with all in it), in the same folder.
        return (parent, rest => by < 0 ? rest.IndexOf(next) : Block(c, rest, next).end);
    }

    /// Whether Step(row, by) can move the row.
    public static bool CanStep(this ClientConfig c, ListRow row, int by, Func<string, bool>? collapsed = null) =>
        Plan(c, row, by, collapsed) is not null;

    /// Moves a policy or a whole folder one place up (-1) or down (1); see Plan.
    /// collapsed(name) tells which folders the person has closed: those are
    /// passed in one step instead of entered.
    public static bool Step(this ClientConfig c, ListRow row, int by, Func<string, bool>? collapsed = null)
    {
        if (Plan(c, row, by, collapsed) is not { } plan) return false;
        if (row.IsFolder && plan.into is { } target && c.IsIn(target, row.Folder!)) return false;
        var seq = c.TreeSequence();
        var (start, end) = Block(c, seq, row);
        if (start < 0) return false;
        var chunk = seq.GetRange(start, end - start);
        seq.RemoveRange(start, end - start);
        var at = Math.Clamp(plan.at(seq), 0, seq.Count);
        seq.InsertRange(at, chunk);
        SetParent(c, row, plan.into);
        c.Apply(seq);
        return true;
    }

    /// Puts a folder in another one (null: the top level), as its last item.
    public static bool PutFolder(this ClientConfig c, string name, string? parent)
    {
        if (c.Folders.FirstOrDefault(f => f.Name == name) is not { } folder) return false;
        if (parent is not null && c.IsIn(parent, name)) return false;
        if ((folder.Parent ?? "") == (parent ?? "")) return true;
        var seq = c.TreeSequence();
        var row = ListRow.OfFolder(name);
        var (start, end) = Block(c, seq, row);
        var chunk = seq.GetRange(start, end - start);
        seq.RemoveRange(start, end - start);
        var at = parent is null ? seq.Count : Block(c, seq, ListRow.OfFolder(parent)).end;
        seq.InsertRange(Math.Clamp(at, 0, seq.Count), chunk);
        folder.Parent = parent;
        c.Apply(seq);
        return true;
    }

    /// Folders a folder can be put in: all but itself and those inside it.
    public static List<string> ParentChoices(this ClientConfig c, string? name) =>
        c.TreeSequence().Where(r => r.IsFolder && (name is null || !c.IsIn(r.Folder, name))).Select(r => r.Folder!).ToList();
}
