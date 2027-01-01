using Xunit;

namespace SnakeKit.Tests;

public class CodeColoursTests
{
    private static RulePart Part(int start, int len, string kind) => new() { Start = start, Len = len, Kind = kind };

    private static string Marked(string text, List<RulePart> parts)
    {
        var (said, at) = (new System.Text.StringBuilder(), 0);
        foreach (var p in CodeColours.Fitting(parts, text.Length))
        {
            said.Append(text, at, p.Start - at).Append($"‹{p.Kind} {text.Substring(p.Start, p.Len)}›");
            at = p.Start + p.Len;
        }
        return said.Append(text, at, text.Length - at).ToString();
    }

    [Fact]
    public void LeavesOutWhatDoesNotFit()
    {
        Assert.Equal("‹word let› \U0001F600 = ‹number 1›", Marked("let \U0001F600 = 1", Json.Read<CodeColours>("""{"format":"JavaScript","parts":[{"start":0,"len":3,"kind":"word"},{"start":9,"len":1,"kind":"number"}]}""").Parts));
        Assert.Empty(Json.Read<CodeColours>("""{"parts":null}""").Parts);
        Assert.Equal("a‹a b›c", Marked("abc", [Part(-1, 1, "a"), Part(1, 1, "a"), Part(1, 2, "b"), Part(2, 5, "c"), Part(2, 0, "d"), Part(2, int.MaxValue, "e")]));
    }

    [Fact]
    public void KnowsTheColours()
    {
        Assert.Equal(0x76E3EAu, CodeColours.Rgb("call", dark: true));
        Assert.Null(CodeColours.Rgb("later", dark: false));
        Assert.Equal(CodeColours.Rgb("key", false), new ParsedExchange.Run { Kind = "key" }.Colour(dark: false));
    }

    [Fact]
    public void FindsTheTypeOfABody()
    {
        Assert.Equal("text/css; charset=utf-8", CodeColours.Type("Accept: */*\rcontent-TYPE : text/css; charset=utf-8"));
        Assert.Equal("text/html", CodeColours.Type("a: b\r\nContent-Type: text/html\r\n"));
        Assert.Equal("application/json", CodeColours.Type("Content-Type: application/grpc", "protobuf"));
        Assert.Equal("", CodeColours.Type("content-type"));
    }

    [Fact]
    public void LinesHaveColours()
    {
        var code = Json.Read<ShownCode>("""{"code":"x","lines":[{"number":1,"text":"let x","parts":[{"start":0,"len":3,"kind":"word"}]},{"text":"y","parts":null}]}""");
        Assert.Equal("‹word let› x", Marked(code.Lines[0].Text, code.Lines[0].Parts));
        Assert.Empty(code.Lines[1].Parts);
    }

    [Fact]
    public async Task TheSampleHasColours()
    {
        const string code = "if (r.includes(\"/ads\")) return 12; // hi";
        var got = await new DemoHelper().ColoursAsync(code, CodeColours.Script);
        Assert.Equal("‹word if› (r.‹call includes›(‹string \"/ads\"›)) ‹word return› ‹number 12›; ‹comment // hi›", Marked(code, got.Parts));
    }

    [Fact]
    public void TheLookIsAnotherOneForOtherColoursOrTheOtherTheme()
    {
        static List<RulePart> Parts(string kind) => [new RulePart { Start = 0, Len = 3, Kind = kind }];
        var look = CodeColours.Look(Parts("word"), dark: false);
        Assert.Equal(look, CodeColours.Look(Parts("word"), false));
        Assert.NotEqual(look, CodeColours.Look(Parts("word"), true));
        Assert.NotEqual(look, CodeColours.Look(Parts("call"), false));
        Assert.NotEqual(look, CodeColours.Look([], false));
    }
}
