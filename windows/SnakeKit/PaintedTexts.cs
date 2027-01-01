namespace SnakeKit;

/// With which look (colours and marks, as one number) each text of a box was
/// painted, to know whether a text that undo brings back still looks right.
public sealed class PaintedTexts
{
    private readonly Dictionary<(int Length, int Hash), int?> looks = [];
    private readonly HashSet<(int Length, int Hash)> typed = [];

    private static (int, int) Key(string text) => (text.Length, text.GetHashCode());

    /// A text that had two looks can come back with either: it is never right.
    public void Painted(string text, int look) =>
        looks[Key(text)] = looks.TryGetValue(Key(text), out var had) && had != look ? null : look;

    /// Typed again, it has the colours of the text before it: from now on it has two
    /// looks, also if it was not painted the first time.
    public void Typed(string text)
    {
        if (!typed.Add(Key(text)) || looks.ContainsKey(Key(text))) looks[Key(text)] = null;
    }

    public bool IsRight(string text, int look) => looks.TryGetValue(Key(text), out var had) && had == look;
}

public sealed partial class RulesCheck
{
    /// All that decides how the text is painted, as one number.
    public int Look(bool dark)
    {
        var all = new HashCode();
        all.Add(dark);
        foreach (var line in Lines)
        {
            all.Add(line.Line);
            foreach (var p in line.Parts) all.Add((p.Start, p.Len, p.Kind));
            if (line.Mark is { } m && (line.Error ?? line.Warning) is not null) all.Add((m.Start, m.Len, line.Error is not null));
        }
        return all.ToHashCode();
    }
}
