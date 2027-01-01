namespace SnakeKit;

/// How a letter looks in a box that colours its text.
public readonly record struct Ink(uint Rgb, bool Bold = false, bool Wavy = false);

/// Letters to give a look. Was: the look that they have by then (null: not known).
public readonly record struct Stroke(int Start, int End, Ink Ink, Ink? Was);

/// What to paint in a box so that each letter looks right, with few steps: each
/// is slow in a box with thousands of colours. So it knows how each letter looks
/// now, and after typing only the lines that were typed in are painted.
public sealed class Strokes
{
    private string text = "";
    /// The look of each letter of text (null: not known); null: none is known.
    private Ink?[]? now;

    /// How the letters look is not known any more.
    public void Lost() => now = null;

    /// The text was typed in: the lines that changed have to be painted.
    /// (Where several lines were put in at once over others, call Lost too.)
    public void Typed(string text)
    {
        if (now is not null && text != this.text)
        {
            var (was, most) = (this.text, Math.Min(this.text.Length, text.Length));
            var (start, end) = (0, 0);
            while (start < most && was[start] == text[start]) start++;
            while (end < most && was[^(end + 1)] == text[^(end + 1)]) end++;
            // Where lines are alike, it is not known which of them is the new one.
            (start, end) = (Math.Min(start, most - end), Math.Min(end, most - start));
            // Whole lines: what is put in over a word can begin as that word did.
            while (start > 0 && text[start - 1] != '\n') start--;
            while (end > 0 && text[^end] != '\n') end--;
            var next = new Ink?[text.Length];
            Array.Copy(now, next, start);
            Array.Copy(now, now.Length - end, next, next.Length - end, end);
            now = next;
        }
        this.text = text;
    }

    /// All letters of the text have these looks, without being painted.
    public void Right(string text, Ink[] looks) => (this.text, now) = (text, [.. looks.Select(x => (Ink?)x)]);

    /// What to paint so that the letters have these looks.
    public List<Stroke> To(string text, Ink[] looks)
    {
        Typed(text);
        bool Wrong(int i) => text[i] != '\n' && now?[i] != looks[i];
        var (first, last) = (0, text.Length - 1);
        while (first <= last && !Wrong(first)) first++;
        while (last >= first && !Wrong(last)) last--;
        List<Stroke> wrong = [], all = [];
        for (var i = first; i <= last;)
        {
            // Lines that look the same are one stroke: the end of a line shows no look.
            var from = i;
            while (from <= last && text[from] == '\n') from++;
            var ink = looks[from];
            var (end, bad) = (from + 1, Wrong(from));
            for (i = end; i <= last && (text[i] == '\n' || looks[i] == ink); i++)
                if (text[i] != '\n') (end, bad) = (i + 1, bad || Wrong(i));
            all.Add(new Stroke(from, end, ink, null));
            if (bad) wrong.Add(all[^1]);
        }
        Right(text, looks);
        // Most of it in one stroke, and then the rest, where that is less to do.
        if (all.Count == 0) return [];
        var ground = all.CountBy(s => s.Ink).MaxBy(x => x.Value).Key;
        List<Stroke> over = [new Stroke(first, last + 1, ground, null), .. all.Where(s => s.Ink != ground).Select(s => s with { Was = ground })];
        return over.Count < wrong.Count ? over : wrong;
    }
}
