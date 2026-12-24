namespace SnakeKit;

/// One row of the policy list: a folder's header or a policy.
public readonly record struct ListRow(string? Folder, int Policy)
{
    public static ListRow OfFolder(string name) => new(name, 0);
    public static ListRow OfPolicy(int id) => new(null, id);
    public bool IsFolder => Folder is not null;
    public override string ToString() => IsFolder ? "folder " + Folder : "policy " + Policy;
}

/// A shown row and where it is on screen, top to bottom.
public readonly record struct RowBox(ListRow Row, int Depth, double MinY, double MaxY)
{
    public double MidY => (MinY + MaxY) / 2;
}

/// Where a dragged row lands, and where the drop line shows it.
/// Folder: the folder it goes into (null: the top level); Index: its place
/// among what that folder holds without the dragged row; Depth: the drop
/// line's indent; LineY: where the line is drawn; Moves: false when the
/// row would stay where it is.
public sealed record DropPlan(string? Folder, int Index, int Depth, double LineY, bool Moves);

/// The policy list as a tree: folders hold policies and folders.
///
/// The config keeps the list flat (policies in order, each with its
/// folder; folders with parent, and at for a folder with no policies in
/// it). The tree is how the list shows and how a move moves rows; Write
/// puts it back in the config. The same rules as the Mac app
/// (mac/Sources/SnakeKit/PolicyTree.swift) and the project's
/// policy-list-rules.md, so every app writes the same order.
public sealed class PolicyTree
{
    // What each folder holds, in order; "" is the top level (folder names are never empty).
    private readonly Dictionary<string, List<ListRow>> children = new() { [""] = [] };
    // The folders that hold what follows a router: no row goes in or out.
    private readonly HashSet<string> closed = [];

    private static string Key(string? folder) => folder ?? "";

    private PolicyTree() { }

    /// The tree a config shows. Rows in one folder sort by where they
    /// are: a policy by its place in policies, a folder by its first
    /// policy (at any depth) or, with none, by its at (unset: the end); a
    /// folder goes before a policy at the same place, and folders at one
    /// place keep the order of folders. A policy whose folder is unknown,
    /// and a folder whose parent is unknown or that is in a loop of
    /// folders, show at the top level.
    public PolicyTree(ClientConfig c)
    {
        var order = new Dictionary<string, int>();
        for (var i = 0; i < c.Folders.Count; i++)
            if (c.Folders[i].Name.Length > 0) order.TryAdd(c.Folders[i].Name, i);
        closed.UnionWith(c.Folders.Where(f => f.From is not null).Select(f => f.Name));
        var up = new Dictionary<string, string?>();
        foreach (var name in order.Keys)
        {
            var p = c.Folders[order[name]].Parent;
            up[name] = !string.IsNullOrEmpty(p) && p != name && order.ContainsKey(p) ? p : null;
        }
        foreach (var name in order.Keys.ToList())
        {
            var seen = new HashSet<string> { name };
            var next = up[name];
            while (next is not null)
            {
                if (!seen.Add(next)) { up[name] = null; break; }
                next = up.GetValueOrDefault(next);
            }
        }
        List<string> Chain(string? name)
        {
            var outList = new List<string>();
            var next = name;
            while (next is not null && order.ContainsKey(next) && !outList.Contains(next))
            {
                outList.Add(next);
                next = up.GetValueOrDefault(next);
            }
            return outList;
        }
        var first = new Dictionary<string, int>();
        var policyParent = new List<string?>();
        for (var i = 0; i < c.Policies.Count; i++)
        {
            var f = c.Policies[i].Folder is { } pf && order.ContainsKey(pf) ? pf : null;
            policyParent.Add(f);
            foreach (var n in Chain(f)) first.TryAdd(n, i);
        }
        var keyed = new Dictionary<string, List<((int, int, int) key, ListRow row)>>();
        void Add(string? parent, (int, int, int) k, ListRow r)
        {
            if (!keyed.TryGetValue(Key(parent), out var l)) keyed[Key(parent)] = l = [];
            l.Add((k, r));
        }
        var ids = new HashSet<int>();
        for (var i = 0; i < c.Policies.Count; i++)
            if (ids.Add(c.Policies[i].Id)) Add(policyParent[i], (i, 1, 0), ListRow.OfPolicy(c.Policies[i].Id));
        var total = c.Policies.Count;
        foreach (var (name, n) in order)
        {
            var at = first.TryGetValue(name, out var a) ? a : c.Folders[n].At ?? total;
            Add(up[name], (Math.Clamp(at, 0, total), 0, n), ListRow.OfFolder(name));
        }
        foreach (var (parent, rows) in keyed) children[parent] = rows.OrderBy(x => x.key).Select(x => x.row).ToList();
        foreach (var name in order.Keys) children.TryAdd(name, []);
    }

    public PolicyTree Copy()
    {
        var t = new PolicyTree();
        foreach (var (k, v) in children) t.children[k] = [.. v];
        t.closed.UnionWith(closed);
        return t;
    }

    /// Same rows in the same folders, in the same order.
    public bool SameAs(PolicyTree o) =>
        children.Count == o.children.Count && children.All(kv => o.children.TryGetValue(kv.Key, out var v) && v.SequenceEqual(kv.Value));

    /// What a folder holds (null: the top level), in order.
    public List<ListRow> Rows(string? folder) => children.TryGetValue(Key(folder), out var l) ? l : [];

    public bool Has(ListRow row) => children.Values.Any(l => l.Contains(row));

    /// The folder a row is in (null: the top level, or not in the tree).
    public string? ParentOf(ListRow row)
    {
        foreach (var (k, l) in children) if (l.Contains(row)) return k.Length == 0 ? null : k;
        return null;
    }

    /// Whether a folder holds what follows a router, and nothing else.
    public bool IsRouters(string? folder) => folder is not null && closed.Contains(folder);

    /// Whether a row stays where it is: a policy that follows a router.
    public bool Stays(ListRow row) => IsRouters(ParentOf(row));

    /// The folders a row is in, outermost first (empty at the top level).
    public List<string> PathOf(ListRow row)
    {
        var outList = new List<string>();
        var next = ParentOf(row);
        while (next is not null && !outList.Contains(next))
        {
            outList.Insert(0, next);
            next = ParentOf(ListRow.OfFolder(next));
        }
        return outList;
    }

    public int Depth(ListRow row) => PathOf(row).Count;

    /// True when row is inside the folder name, at any depth.
    public bool IsInside(ListRow row, string name) => PathOf(row).Contains(name);

    /// Every row, top to bottom, with how deep it sits. What is in a
    /// folder of closed is left out.
    public List<(ListRow Row, int Depth)> Shown(Func<string, bool>? closed = null)
    {
        var outList = new List<(ListRow, int)>();
        void Walk(string? folder, int depth)
        {
            foreach (var r in Rows(folder))
            {
                outList.Add((r, depth));
                if (r.IsFolder && closed?.Invoke(r.Folder!) != true) Walk(r.Folder, depth + 1);
            }
        }
        Walk(null, 0);
        return outList;
    }

    /// Moves a row (a folder with all in it) into folder (null: the top
    /// level), to place index among what that folder holds without the
    /// moved row. Does nothing for an unknown row or folder, or for a
    /// folder moved into itself. Returns whether the tree changed.
    public bool Move(ListRow row, string? folder, int index)
    {
        if (!Has(row) || !children.ContainsKey(Key(folder)) || Stays(row) || IsRouters(folder)) return false;
        if (row.IsFolder)
        {
            if (folder == row.Folder) return false;
            if (folder is not null && IsInside(ListRow.OfFolder(folder), row.Folder!)) return false;
        }
        var from = ParentOf(row);
        var before = Copy();
        children[Key(from)].Remove(row);
        var list = children[Key(folder)];
        list.Insert(Math.Clamp(index, 0, list.Count), row);
        return !SameAs(before);
    }

    /// Puts the tree back in a config: the order of policies, each
    /// policy's folder, each folder's parent, the at of folders with no
    /// policies in them, and the order of folders (as the headers show).
    public void Write(ClientConfig c)
    {
        var old = new PolicyTree(c);
        var byId = new Dictionary<int, Policy>();
        foreach (var p in c.Policies) byId.TryAdd(p.Id, p);
        var policies = new List<Policy>();
        var folderNames = new List<string>();
        var before = new Dictionary<string, int>();
        var holds = new Dictionary<string, int>();
        void Walk(string? folder)
        {
            foreach (var r in Rows(folder))
            {
                if (!r.IsFolder)
                {
                    if (!byId.Remove(r.Policy, out var p)) continue;
                    // Only a row that moved gets a new folder, so a name
                    // this app does not know is kept as it was.
                    if (!old.Has(r) || old.ParentOf(r) != folder) p.Folder = folder;
                    policies.Add(p);
                    continue;
                }
                var name = r.Folder!;
                folderNames.Add(name);
                before[name] = policies.Count;
                Walk(name);
                holds[name] = policies.Count - before[name];
            }
        }
        Walk(null);
        // Policies the tree does not have (the same id twice) stay, at the end.
        var seen = new HashSet<int>();
        policies.AddRange(c.Policies.Where(p => !seen.Add(p.Id)));
        c.Policies = policies;
        var rank = new Dictionary<string, int>();
        for (var i = 0; i < folderNames.Count; i++) rank.TryAdd(folderNames[i], i);
        foreach (var f in c.Folders)
        {
            if (!rank.ContainsKey(f.Name)) continue;
            var up = ParentOf(ListRow.OfFolder(f.Name));
            if (old.ParentOf(ListRow.OfFolder(f.Name)) != up) f.Parent = up;
            // Unset: a folder that has policies (they place it), and the end of the list.
            int? at = holds.GetValueOrDefault(f.Name) == 0 ? before.GetValueOrDefault(f.Name) : null;
            f.At = at == policies.Count ? null : at;
        }
        c.Folders = c.Folders.Select((f, i) => (f, i)).OrderBy(x => rank.GetValueOrDefault(x.f.Name, int.MaxValue)).ThenBy(x => x.i).Select(x => x.f).ToList();
    }

    /// Where the dragged row lands with the pointer at height y. boxes are
    /// the rows on screen, top to bottom, the dragged row (and what is in
    /// it) still among them. The rules are the same on every platform
    /// (policy-list-rules.md):
    /// 1. A drop goes between the row above (A) and the row below (B), not
    ///    counting the dragged row and what is in it; the pointer picks the
    ///    pair it is between, measured from the middle of A to the middle of B.
    /// 2. Depths allowed: from B's depth (0 at the end) up to A's depth, one
    ///    more when A is a folder, open or closed (into it).
    /// 3. The pointer's height picks the depth: the part nearest A is the
    ///    deepest, each equal part further down one level out.
    /// 4. At the row's own place: over the row nothing changes; A's lower
    ///    half picks the deeper depths, B's upper half the outer ones.
    /// 5. The line is drawn where A and B meet; at the row's own place
    ///    above the row, or under it when the row moves out.
    /// 6. It lands in the folder at that depth on the way down to A, in
    ///    front of B when B is in that folder, else as its last row.
    /// 7. Nothing goes in or out of the folder of a router's policies: its
    ///    depth is not one of those of rule 2, and between two of its rows
    ///    there is no place.
    public DropPlan? Plan(ListRow item, IReadOnlyList<RowBox> boxes, double y)
    {
        var ownAt = boxes.ToList().FindIndex(b => b.Row == item);
        if (ownAt < 0 || Stays(item)) return null;
        var own = boxes[ownAt];
        var last = boxes[^1];
        bool IsDragged(ListRow r) => r == item || (item.IsFolder && IsInside(r, item.Folder!));
        var draggedMaxY = boxes.LastOrDefault(b => IsDragged(b.Row)).MaxY;
        var rest = boxes.Where(b => !IsDragged(b.Row)).ToList();
        // Rule 1.
        var slot = rest.Count(b => b.MidY <= y);
        var ownSlot = rest.Count(b => b.MinY < own.MinY);
        RowBox? above = slot > 0 ? rest[slot - 1] : null;
        RowBox? below = slot < rest.Count ? rest[slot] : null;
        // Rule 2.
        var top = above is { } a0 ? a0.Depth + (a0.Row.IsFolder ? 1 : 0) : 0;
        var low = Math.Min(below?.Depth ?? 0, top);
        var way = new List<string>(); // the folders down to A, outermost first
        if (above is { } a1)
        {
            way = PathOf(a1.Row);
            if (a1.Row.IsFolder) way.Add(a1.Row.Folder!);
        }
        if (top > 0 && top <= way.Count && IsRouters(way[top - 1])) // Rule 7.
        {
            if (low == top) return null;
            top--;
        }
        // Rules 3 and 4.
        int depth;
        var zoneStart = above?.MidY ?? boxes[0].MinY;
        var zoneEnd = below?.MidY ?? last.MaxY + (last.MaxY - last.MinY) / 2;
        static int Part(double y, double a, double b, int deepest, int shallowest)
        {
            var count = deepest - shallowest + 1;
            if (count <= 1 || b <= a) return deepest;
            var n = (int)Math.Floor((y - a) / (b - a) * count);
            return deepest - Math.Clamp(n, 0, count - 1);
        }
        if (slot == ownSlot)
        {
            var stay = Math.Min(Math.Max(own.Depth, low), top);
            if (y < own.MinY) depth = stay == top ? stay : Part(y, zoneStart, own.MinY, top, stay + 1);
            else if (y >= draggedMaxY) depth = stay == low ? stay : Part(y, draggedMaxY, zoneEnd, stay - 1, low);
            else depth = stay;
        }
        else depth = Part(y, zoneStart, zoneEnd, top, low);
        // Rule 6.
        var folder = depth == 0 || depth > way.Count ? null : way[depth - 1];
        var siblings = Rows(folder).Where(r => r != item).ToList();
        var index = below is { } b1 && siblings.IndexOf(b1.Row) is var bi and >= 0 ? bi : siblings.Count;
        var moves = Copy().Move(item, folder, index);
        // Rule 5.
        var lineY = slot == ownSlot ? (depth < own.Depth ? draggedMaxY : own.MinY) : below?.MinY ?? last.MaxY;
        return new DropPlan(folder, index, depth, lineY, moves);
    }
}

/// The config side of the list: folders' chains (for settings) and moves
/// that write the tree back.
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

    /// True when folder is ancestor or inside it, at any depth.
    public static bool IsIn(this ClientConfig c, string? folder, string ancestor) =>
        c.FolderChain(folder).Any(f => f.Name == ancestor);

    /// Keeps what is in each folder together, as the list shows it, and places empty folders.
    public static void GroupFolders(this ClientConfig c) => new PolicyTree(c).Write(c);

    /// Moves a row (a folder with all in it) into folder (null: the top
    /// level) at place index among what it holds without the row.
    public static bool Move(this ClientConfig c, ListRow row, string? folder, int index)
    {
        var t = new PolicyTree(c);
        if (!t.Move(row, folder, index)) return false;
        t.Write(c);
        return true;
    }

    /// Puts a row in a folder (null: the top level) as its last row.
    public static bool MoveToEnd(this ClientConfig c, ListRow row, string? folder) => c.Move(row, folder, int.MaxValue);

    /// Where an arrow step would put a row: (folder, index), or null when
    /// it cannot move. The arrows walk a row through the tree one place
    /// at a time, as the keyboard way to do what a drag does:
    /// - past the row next to it in the same folder (a policy, or a
    ///   closed folder with all in it);
    /// - into the open folder next to it (at its near end);
    /// - out of its folder at the folder's edge (just past the folder).
    /// The folder of a router's policies is passed in one step, and they
    /// stay in it.
    private static (string? folder, int index)? StepTo(PolicyTree t, ListRow row, int by, Func<string, bool>? closed)
    {
        if (!t.Has(row) || t.Stays(row)) return null;
        var parent = t.ParentOf(row);
        var siblings = t.Rows(parent);
        var i = siblings.IndexOf(row);
        var j = i + by;
        if (j < 0 || j >= siblings.Count)
        {
            if (parent is null) return null;
            var outer = t.ParentOf(ListRow.OfFolder(parent));
            var at = t.Rows(outer).IndexOf(ListRow.OfFolder(parent));
            return (outer, by < 0 ? at : at + 1);
        }
        var next = siblings[j];
        if (next.IsFolder && !t.IsRouters(next.Folder) && closed?.Invoke(next.Folder!) != true)
            return (next.Folder, by > 0 ? 0 : int.MaxValue);
        // Past the neighbour; index among the siblings without the row.
        return (parent, by < 0 ? j : j);
    }

    /// Whether Step(row, by) can move the row.
    public static bool CanStep(this ClientConfig c, ListRow row, int by, Func<string, bool>? closed = null) =>
        StepTo(new PolicyTree(c), row, by, closed) is not null;

    /// Moves a policy or a whole folder one place up (-1) or down (1).
    /// closed(name) tells which folders are closed: passed in one step.
    public static bool Step(this ClientConfig c, ListRow row, int by, Func<string, bool>? closed = null)
    {
        var t = new PolicyTree(c);
        if (StepTo(t, row, by, closed) is not { } to) return false;
        if (!t.Move(row, to.folder, to.index)) return false;
        t.Write(c);
        return true;
    }

    /// Puts a folder in another one (null: the top level), as its last row.
    public static bool PutFolder(this ClientConfig c, string name, string? parent)
    {
        var t = new PolicyTree(c);
        var row = ListRow.OfFolder(name);
        if (!t.Has(row)) return false;
        if (t.ParentOf(row) == parent) return true;
        if (!t.Move(row, parent, int.MaxValue)) return false;
        t.Write(c);
        return true;
    }

    /// Folders a folder can be put in: all but itself, those inside it and
    /// those of routers.
    public static List<string> ParentChoices(this ClientConfig c, string? name)
    {
        var t = new PolicyTree(c);
        return t.Shown().Where(r => r.Row.IsFolder && !t.IsRouters(r.Row.Folder) && (name is null || (r.Row.Folder != name && !t.IsInside(r.Row, name)))).Select(r => r.Row.Folder!).ToList();
    }
}
