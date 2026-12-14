using System.Text.Json;
using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

/// The list rules every app shares (policy-list-rules.md), ported from
/// the Mac's suite PolicyListMoves.
public class PolicyListMoves
{
    /// 1, folder F (2, 3), 4, folder G (5), empty folder E.
    static ClientConfig Sample() => new()
    {
        Policies = [new Policy { Id = 1, Name = "1" }, new Policy { Id = 2, Name = "2", Folder = "F" }, new Policy { Id = 3, Name = "3", Folder = "F" }, new Policy { Id = 4, Name = "4" }, new Policy { Id = 5, Name = "5", Folder = "G" }],
        Folders = [new Folder { Name = "F" }, new Folder { Name = "G" }, new Folder { Name = "E" }],
    };

    /// 1, folder A (2, folder B (3, folder C (4))), 5: three folders deep.
    static ClientConfig Nested() => new()
    {
        Policies = [new Policy { Id = 1, Name = "1" }, new Policy { Id = 2, Name = "2", Folder = "A" }, new Policy { Id = 3, Name = "3", Folder = "B" }, new Policy { Id = 4, Name = "4", Folder = "C" }, new Policy { Id = 5, Name = "5" }],
        Folders = [new Folder { Name = "A" }, new Folder { Name = "B", Parent = "A" }, new Folder { Name = "C", Parent = "B" }],
    };

    const double H = 40;
    static ListRow P(int id) => ListRow.OfPolicy(id);
    static ListRow F(string n) => ListRow.OfFolder(n);
    static Func<string, bool> Closed(params string[] names) => n => names.Contains(n);

    static List<RowBox> Boxes(ClientConfig c, Func<string, bool>? closed = null) =>
        new PolicyTree(c).Shown(closed).Select((r, i) => new RowBox(r.Row, r.Depth, i * H, (i + 1) * H)).ToList();

    static double Y(ClientConfig c, ListRow over, double part, Func<string, bool>? closed = null) =>
        Boxes(c, closed).First(b => b.Row == over).MinY + part * H;

    static DropPlan Plan(ClientConfig c, ListRow item, ListRow over, double part, Func<string, bool>? closed = null) =>
        new PolicyTree(c).Plan(item, Boxes(c, closed), Y(c, over, part, closed))!;

    static string Drop(ClientConfig c, ListRow item, ListRow over, double part, Func<string, bool>? closed = null)
    {
        c = Copy(c);
        var p = Plan(c, item, over, part, closed);
        c.Move(item, p.Folder, p.Index);
        return Shape(c);
    }

    static ClientConfig Copy(ClientConfig c) => Json.Read<ClientConfig>(Json.Write(c));

    /// Rows as text: a folder as "F[" … "]", a policy by its id.
    static string Shape(ClientConfig c) => Shape(new PolicyTree(c));

    static string Shape(PolicyTree t)
    {
        string Walk(string? folder) => string.Join(" ", t.Rows(folder).Select(r => r.IsFolder ? r.Folder + "[" + Walk(r.Folder) + "]" : r.Policy.ToString()));
        return Walk(null);
    }

    [Fact]
    public void TreeFollowsTheConfig()
    {
        var c = Sample();
        Assert.Equal("1 F[2 3] 4 G[5] E[]", Shape(c));
        Assert.Equal([P(1), F("F"), P(4), F("G"), P(5), F("E")], new PolicyTree(c).Shown(Closed("F")).Select(x => x.Row));
        Assert.Equal([0, 0, 1, 1, 0, 0, 1, 0], new PolicyTree(c).Shown().Select(x => x.Depth));
        Assert.Equal("1 A[2 B[3 C[4]]] 5", Shape(Nested()));
        Assert.Equal(["A", "B", "C"], new PolicyTree(Nested()).PathOf(P(4)));
    }

    [Fact]
    public void EmptyFoldersKeepTheirPlace()
    {
        var c = Sample();
        c.Move(F("E"), null, 1);
        Assert.Equal("1 E[] F[2 3] 4 G[5]", Shape(c));
        Assert.Equal(1, c.Folders.First(f => f.Name == "E").At);
        c.Move(F("E"), null, 0);
        Assert.Equal("E[] 1 F[2 3] 4 G[5]", Shape(c));
        c.Move(F("E"), "F", 2);
        Assert.Equal("1 F[2 3 E[]] 4 G[5]", Shape(c));
        Assert.Equal("F", c.Folders.First(f => f.Name == "E").Parent);
        // The config alone gives the same list back (as a new launch reads it).
        Assert.Equal("1 F[2 3 E[]] 4 G[5]", Shape(Copy(c)));
        // At the end at is unset.
        c.MoveToEnd(F("E"), null);
        Assert.Null(c.Folders.First(f => f.Name == "E").At);
        Assert.Equal("1 F[2 3] 4 G[5] E[]", Shape(c));
    }

    [Fact]
    public void OddConfigsStillShowEveryRow()
    {
        var c = Sample();
        c.Policies[0].Folder = "Gone";
        c.Folders[0].Parent = "G"; c.Folders[1].Parent = "F";
        c.Folders[2].Parent = "Nowhere";
        var t = new PolicyTree(c);
        Assert.Equal(8, t.Shown().Select(x => x.Row).Distinct().Count());
        Assert.Null(t.ParentOf(P(1)));
        Assert.Null(t.ParentOf(F("E")));
        // Grouping keeps the unknown folder name on the policy.
        c.GroupFolders();
        Assert.Equal("Gone", c.Policies.First(p => p.Id == 1).Folder);
    }

    [Fact]
    public void APolicyGoesPastAFolder()
    {
        var c = Sample();
        Assert.Equal("F[2 3] 1 4 G[5] E[]", Drop(c, P(1), P(4), 0.25));
        Assert.Equal("1 4 F[2 3] G[5] E[]", Drop(c, F("F"), P(4), 0.75));
        Assert.Equal("G[5] 1 F[2 3] 4 E[]", Drop(c, F("G"), P(1), 0.1));
    }

    [Fact]
    public void UnderAFoldersLastRowInOrOut()
    {
        var c = Sample();
        var into = Plan(c, P(1), P(3), 0.75);
        Assert.True(into.Folder == "F" && into.Depth == 1 && into.Index == 2);
        var outP = Plan(c, P(1), P(4), 0.25);
        Assert.True(outP.Folder is null && outP.Depth == 0);
        Assert.Equal(outP.LineY, into.LineY);
        Assert.Equal(Y(c, P(4), 0), into.LineY);
        Assert.Equal("F[2 3 1] 4 G[5] E[]", Drop(c, P(1), P(3), 0.75));
        Assert.Equal("1 F[2 3 4] G[5] E[]", Drop(c, P(4), P(3), 0.75));
        Assert.Equal("1 F[2 3 5] 4 G[] E[]", Drop(c, P(5), P(3), 0.75));
    }

    [Fact]
    public void OutOfTheLastFolder()
    {
        var c = Sample();
        c.Folders.RemoveAll(f => f.Name == "E");
        var outP = Plan(c, P(5), P(5), 1.2);
        Assert.True(outP.Folder is null && outP.Depth == 0 && outP.Moves);
        Assert.Equal(Y(c, P(5), 1), outP.LineY);
        Assert.Equal("1 F[2 3] 4 G[] 5", Drop(c, P(5), P(5), 1.2));
        Assert.Equal("1 F[2 3] 4 G[] 5", Drop(c, P(5), P(5), 30));
        Assert.Equal("F[2 3] 4 G[5 1]", Drop(c, P(1), P(5), 0.6));
        Assert.Equal("F[2 3] 4 G[5] 1", Drop(c, P(1), P(5), 1.3));
    }

    [Fact]
    public void EmptyFolders()
    {
        var c = Sample();
        var into = Plan(c, P(1), F("E"), 0.6);
        Assert.True(into.Folder == "E" && into.Depth == 1 && into.Index == 0);
        Assert.Equal("F[2 3] 4 G[5] E[1]", Drop(c, P(1), F("E"), 0.6));
        Assert.Equal("F[2 3] 4 G[5] E[] 1", Drop(c, P(1), F("E"), 1.3));
        Assert.Equal("E[] 1 F[2 3] 4 G[5]", Drop(c, F("E"), P(1), 0.2));
        Assert.Equal("1 F[2 E[] 3] 4 G[5]", Drop(c, F("E"), P(2), 0.75));
        Assert.Equal("1 4 G[5] E[F[2 3]]", Drop(c, F("F"), F("E"), 0.6));
    }

    [Fact]
    public void RightUnderAnEmptyFolder()
    {
        var c = Sample();
        c.Move(F("E"), null, 0);
        Assert.Equal("E[] 1 F[2 3] 4 G[5]", Shape(c));
        var into = Plan(c, P(1), F("E"), 0.75);
        Assert.True(into.Folder == "E" && into.Depth == 1 && into.Moves);
        Assert.Equal(Y(c, F("E"), 1), into.LineY);
        foreach (var part in new[] { 0.0, 0.3, 0.6, 0.99 })
        {
            var stay = Plan(c, P(1), P(1), part);
            Assert.True(!stay.Moves && stay.Depth == 0 && stay.LineY == into.LineY);
        }
        Assert.Equal("E[1] F[2 3] 4 G[5]", Drop(c, P(1), F("E"), 0.75));
    }

    [Fact]
    public void ClosedFolders()
    {
        var c = Sample();
        var closed = Closed("F");
        var p4 = Plan(c, P(4), F("F"), 0.6, closed);
        Assert.True(p4.Folder == "F" && p4.Depth == 1 && p4.Index == 2);
        Assert.Equal(Y(c, F("F"), 1, closed), p4.LineY);
        Assert.Equal("1 F[2 3 4] G[5] E[]", Drop(c, P(4), F("F"), 0.6, closed));
        Assert.Equal("1 F[2 3 5] 4 G[] E[]", Drop(c, P(5), F("F"), 0.6, closed));
        Assert.False(Plan(c, P(4), P(4), 0.5, closed).Moves);
        Assert.Equal("F[2 3] 1 4 G[5] E[]", Drop(c, P(1), P(4), 0.2, closed));
        Assert.Equal("F[2 3 1] 4 G[5] E[]", Drop(c, P(1), F("F"), 0.75, closed));
        Assert.Equal("1 4 G[5] E[] F[2 3]", Drop(c, F("F"), F("E"), 1.4, closed));
    }

    [Fact]
    public void OverItselfNothingChanges()
    {
        foreach (var c in new[] { Sample(), Nested() })
            foreach (var b in Boxes(c))
                foreach (var part in new[] { 0.0, 0.25, 0.5, 0.75, 0.99 })
                {
                    var p = Plan(c, b.Row, b.Row, part);
                    Assert.False(p.Moves, $"{b.Row} at {part}");
                    Assert.Equal(b.MinY, p.LineY);
                }
    }

    [Fact]
    public void FirstAndLastPlace()
    {
        var c = Sample();
        Assert.Equal("4 1 F[2 3] G[5] E[]", Drop(c, P(4), P(1), 0.1));
        Assert.Equal(0, Plan(c, P(4), P(1), -5).LineY);
        Assert.Equal("F[2 3] 4 G[5] E[] 1", Drop(c, P(1), F("E"), 9));
        Assert.Equal("1 2 F[3] 4 G[5] E[]", Drop(c, P(2), F("F"), 0.2));
        var first = Plan(c, P(4), F("F"), 0.8);
        Assert.True(first.Folder == "F" && first.Index == 0 && first.Depth == 1);
    }

    [Fact]
    public void NestedFolders()
    {
        var c = Nested();
        var seen = new List<int>();
        for (var step = 0; step < 40; step++)
        {
            var p = new PolicyTree(c).Plan(P(1), Boxes(c), Y(c, P(4), 0.5) + step)!;
            if (seen.Count == 0 || seen[^1] != p.Depth) seen.Add(p.Depth);
            Assert.Equal(Y(c, P(5), 0), p.LineY);
        }
        Assert.Equal([3, 2, 1, 0], seen);
        Assert.Equal("A[2 B[3 C[4 1]]] 5", Drop(c, P(1), P(4), 0.55));
        Assert.Equal("A[2 B[3 C[4] 1]] 5", Drop(c, P(1), P(4), 0.8));
        Assert.Equal("A[2 B[3 C[4]] 1] 5", Drop(c, P(1), P(5), 0.05));
        Assert.Equal("A[2 B[3 C[4]]] 1 5", Drop(c, P(1), P(5), 0.4));
        Assert.Equal("1 A[2 B[3 C[] 4]] 5", Drop(c, P(4), P(5), 0.05));
        Assert.Equal("1 A[2 B[3 C[]] 4] 5", Drop(c, P(4), P(5), 0.25));
        Assert.Equal("1 A[2 B[3 C[]]] 4 5", Drop(c, P(4), P(5), 0.45));
        Assert.Equal("1 A[2 C[4] B[3]] 5", Drop(c, F("C"), P(2), 0.75));
        Assert.Equal("B[3 C[4]] 1 A[2] 5", Drop(c, F("B"), P(1), 0.2));
    }

    [Fact]
    public void AFolderNeverGoesIntoItself()
    {
        var c = Nested();
        for (var y = -10.0; y <= 300; y += 1)
        {
            var p = new PolicyTree(c).Plan(F("A"), Boxes(c), y)!;
            Assert.True(p.Folder is null && p.Depth == 0);
        }
        var t = new PolicyTree(c);
        Assert.False(t.Move(F("A"), "C", 0));
        Assert.False(t.Move(F("A"), "A", 0));
        Assert.True(t.SameAs(new PolicyTree(c)));
    }

    [Fact]
    public void EveryRowToEveryHeight()
    {
        var mixed = Nested();
        mixed.Folders.Add(new Folder { Name = "E" });
        mixed.Folders.Add(new Folder { Name = "I", Parent = "E" });
        var cases = new (ClientConfig c, Func<string, bool>? closed)[]
        {
            (Sample(), null), (Sample(), Closed("F")), (Sample(), Closed("F", "G", "E")),
            (Nested(), null), (Nested(), Closed("B")), (Nested(), Closed("A")), (mixed, null), (mixed, Closed("C", "E")),
        };
        foreach (var (c, closed) in cases)
        {
            var tree = new PolicyTree(c);
            var all = tree.Shown().Select(x => x.Row).ToHashSet();
            var bs = Boxes(c, closed);
            foreach (var b in bs)
            {
                var lastLine = double.NegativeInfinity;
                for (var y = -20.0; y < bs[^1].MaxY + 80; y += 1)
                {
                    var p = tree.Plan(b.Row, bs, y);
                    Assert.NotNull(p);
                    Assert.True(p!.LineY >= lastLine, $"the line went up: {b.Row} at {y}");
                    lastLine = p.LineY;
                    var after = tree.Copy();
                    Assert.Equal(p.Moves, after.Move(b.Row, p.Folder, p.Index));
                    Assert.True(all.SetEquals(after.Shown().Select(x => x.Row)));
                    Assert.Equal(p.Depth, after.Depth(b.Row));
                    var saved = Copy(c);
                    after.Write(saved);
                    Assert.True(new PolicyTree(saved).SameAs(after), $"{b.Row} at {y} in {Shape(c)}");
                    Assert.Equal(c.Policies.Count, saved.Policies.Count);
                    Assert.Equal(c.Folders.Count, saved.Folders.Count);
                }
            }
        }
    }

    [Fact]
    public void MovingAPolicyKeepsFoldersTogether()
    {
        var c = Sample();
        c.MoveToEnd(P(4), "F");
        Assert.Equal("1 F[2 3 4] G[5] E[]", Shape(c));
        c.Move(P(1), "G", 0);
        Assert.Equal("F[2 3 4] G[1 5] E[]", Shape(c));
        c.MoveToEnd(F("G"), "E");
        Assert.Equal("F[2 3 4] E[G[1 5]]", Shape(c));
        Assert.Equal([2, 3, 4, 1, 5], c.Policies.Select(p => p.Id));
        Assert.Equal(["F", "E", "G"], c.Folders.Select(f => f.Name));
    }
}
