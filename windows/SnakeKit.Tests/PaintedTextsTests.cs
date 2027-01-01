using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class PaintedTextsTests
{
    private static RulesCheck Check(string? error) => new()
    {
        Lines = [new RuleLine { Line = 1, Error = error, Mark = new RulePart { Start = 0, Len = 3 }, Parts = [new RulePart { Start = 0, Len = 3, Kind = RulePart.Domain }] }],
    };

    [Fact]
    public void ATextIsRightOnlyWithTheLookItWasPaintedWith()
    {
        var painted = new PaintedTexts();
        var look = Check(null).Look(dark: false);
        Assert.False(painted.IsRight("a.b", look));
        painted.Painted("a.b", look);
        painted.Painted("a.b", look);
        Assert.True(painted.IsRight("a.b", Check(null).Look(false)));
        Assert.False(painted.IsRight("a.b", Check(null).Look(true)));
        Assert.False(painted.IsRight("a.b", Check("No such tag").Look(false)));
        Assert.False(painted.IsRight("a.c", look));
    }

    [Fact]
    public void ATextThatWasTypedAgainIsPaintedAgain()
    {
        var painted = new PaintedTexts();
        var look = Check(null).Look(false);
        painted.Typed("a.b");
        painted.Painted("a.b", look);
        Assert.True(painted.IsRight("a.b", look));
        painted.Typed("a.b");
        painted.Painted("a.b", look);
        Assert.False(painted.IsRight("a.b", look));
    }

    [Fact]
    public void ATextThatWasTypedTwiceBeforeItWasPaintedIsPaintedAgain()
    {
        var painted = new PaintedTexts();
        var look = Check(null).Look(false);
        painted.Typed("a.b");
        painted.Typed("a.");
        painted.Typed("a.b");
        painted.Painted("a.b", look);
        Assert.False(painted.IsRight("a.b", look));
    }

    [Fact]
    public void ATextWithTwoLooksIsPaintedAgain()
    {
        var painted = new PaintedTexts();
        var (bad, good) = (Check("No such tag").Look(false), Check(null).Look(false));
        painted.Painted("a.b", bad);
        painted.Painted("a.b", good);
        painted.Painted("a.b", good);
        Assert.False(painted.IsRight("a.b", bad));
        Assert.False(painted.IsRight("a.b", good));
    }
}
