using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class StrokesTests
{
    private static readonly Ink Plain = new(0), Red = new(0xFF0000), Blue = new(0x0000FF, Bold: true);

    /// Capitals are red, digits blue.
    private static Ink[] Looks(string text) => [.. text.Select(c => char.IsUpper(c) ? Red : char.IsDigit(c) ? Blue : Plain)];

    /// A box: how its letters look.
    private sealed class Box
    {
        public readonly Strokes Strokes = new();
        public string Text = "";
        public Ink?[] Letters = [];

        /// Puts letters in, which look as the one before them.
        public void Type(int at, int delete, string add)
        {
            var look = at > 0 ? Letters[at - 1] : Plain;
            Letters = [.. Letters[..at], .. add.Select(_ => look), .. Letters[(at + delete)..]];
            Text = Text[..at] + add + Text[(at + delete)..];
            Strokes.Typed(Text);
        }

        public List<Stroke> Paint()
        {
            var strokes = Strokes.To(Text, Looks(Text));
            foreach (var s in strokes)
                for (var i = s.Start; i < s.End; i++)
                {
                    if (s.Was is { } was) Assert.Equal(was, Letters[i]);
                    Letters[i] = s.Ink;
                }
            for (var i = 0; i < Text.Length; i++)
                if (Text[i] != '\n') Assert.Equal(Looks(Text)[i], Letters[i]);
            return strokes;
        }
    }

    [Fact]
    public void LinesThatLookTheSameAreOneStroke()
    {
        var box = new Box();
        box.Type(0, 0, "abc\ndef\n\nghi");
        Assert.Equal([new Stroke(0, 12, Plain, null)], box.Paint());
        Assert.Empty(box.Paint());
    }

    [Fact]
    public void OnlyTheLineThatWasTypedInIsPainted()
    {
        var box = new Box();
        box.Type(0, 0, string.Join("\n", Enumerable.Range(0, 1000).Select(_ => "aB1")));
        Assert.InRange(box.Paint().Count, 1000, 2001);
        box.Type(4, 0, "x");
        Assert.All(box.Paint(), s => Assert.InRange(s.Start, 4, 8));
        box.Type(box.Text.Length, 0, "C");
        Assert.Equal(2, box.Paint().Count(s => s.Start >= box.Text.Length - 4 && s.Ink != Plain));
    }

    [Fact]
    public void ALetterThatWasTypedAgainIsPainted()
    {
        var box = new Box();
        box.Type(0, 0, "a\nB\nc");
        box.Paint();
        box.Type(2, 1, "");
        box.Type(2, 0, "B"); // it looks as what is before it
        Assert.Single(box.Paint());
    }

    [Fact]
    public void ANewLineLikeTheNextOneIsPainted()
    {
        var box = new Box();
        box.Type(0, 0, "1\nB");
        box.Paint();
        box.Type(2, 0, "B\n"); // blue, as what is before it
        Assert.NotEmpty(box.Paint());
    }

    [Fact]
    public void WhenTheLooksAreLostAllIsPainted()
    {
        var box = new Box();
        box.Type(0, 0, "aB\ncD");
        box.Paint();
        Array.Fill(box.Letters, Plain);
        box.Strokes.Lost();
        Assert.NotEmpty(box.Paint());
        box.Strokes.Lost();
        box.Strokes.Right(box.Text, Looks(box.Text));
        Assert.Empty(box.Paint());
    }

    [Fact]
    public void AnyTypingIsPaintedRight()
    {
        var random = new Random(7);
        const string letters = "abAB12\n\n";
        for (var round = 0; round < 200; round++)
        {
            var box = new Box();
            for (var step = 0; step < 40; step++)
            {
                // As one types: letters or lines come or go, or a part of a line gets other letters.
                var at = random.Next(box.Text.Length + 1);
                var delete = random.Next(Math.Min(4, box.Text.Length - at) + 1);
                var add = string.Concat(Enumerable.Range(0, random.Next(6)).Select(_ => letters[random.Next(letters.Length)]));
                if (delete > 0 && add.Length > 0 && (box.Text.Substring(at, delete) + add).Contains('\n')) add = "";
                if (add == box.Text.Substring(at, delete)) continue;
                box.Type(at, delete, add);
                if (random.Next(3) == 0) box.Paint();
            }
            box.Paint();
        }
    }
}
