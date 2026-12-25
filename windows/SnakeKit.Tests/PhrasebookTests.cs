using System.Globalization;
using SnakeKit;
using Xunit;

public class PhrasebookTests
{
    [Fact]
    public void FillsValues()
    {
        var b = new Phrasebook(app: new() { ["{0} on {1}"] = "{1}的{0}", ["Turn On"] = "开启", ["took {0} s"] = "用时 {0} 秒" });
        // As Tr.F: b.Text($"…") would get the finished string.
        string F(FormattableString text) => b.Text(text);
        var (page, name) = ("Policies", "PC");
        Assert.Equal("开启", b.Text("Turn On"));
        Assert.Equal("PC的Policies", F($"{page} on {name}"));
        Assert.Equal("用时 1 秒", F($"took {1.04:0} s"));
        // Without a translation: the English text, its braces too.
        Assert.Equal("Turn PC {off}", F($"Turn {name} {{off}}"));
        // A value that looks like a slot stays as it is.
        Assert.Equal("PC的{1}", F($"{"{1}"} on {name}"));
    }

    /// Several reasons, each by itself, however many.
    [Fact]
    public void ListsOfReasons()
    {
        var b = new Phrasebook(core: new()
        {
            ["{0} is not connected"] = "{0} 未连接",
            ["{0} is still connecting"] = "{0} 仍在连接",
            ["{0}; {1}"] = "{0}；{1}",
            ["{0} leads to {1} (by {2})"] = "{0} 通往 {1}（由 {2}）",
            ["no tunnel ({0})"] = "没有隧道（{0}）",
        });
        Assert.Equal("没有隧道（a 未连接；b 仍在连接；c 未连接）", b.Said("no tunnel (a is not connected; b is still connecting; c is not connected)"));
        Assert.Equal("a 通往 b（由 x; y）；c 未连接", b.Said("a leads to b (by x; y); c is not connected"));
        Assert.Equal("a 未连接；something new", b.Said("a is not connected; something new"));
    }

    [Fact]
    public void HelperTexts()
    {
        var b = new Phrasebook(core: new()
        {
            ["no answer"] = "无应答", ["Blocked: {0}"] = "已拦截：{0}", ["no tunnel \"{0}\""] = "没有隧道“{0}”",
            ["{0}: {1}"] = "{0}：{1}", ["Off"] = "关闭",
        });
        Assert.Equal("无应答", b.Said("no answer"));
        Assert.Equal("已拦截：Home：无应答", b.Said("Blocked: Home: no answer"));
        // A name somebody gave is not a text, whatever it says.
        Assert.Equal("没有隧道“Off”", b.Said("no tunnel \"Off\""));
        Assert.Equal("something new", b.Said("something new"));
        // Translated already, with a colon to type in it.
        Assert.Equal("选项以 ]: 结尾", b.Said("选项以 ]: 结尾"));
        Assert.Equal("", b.Said(""));
    }

    [Fact]
    public void PicksTheFile()
    {
        string? File(string name) => Phrasebook.FileFor(CultureInfo.GetCultureInfo(name));
        Assert.Equal("zh-Hans", File("zh-CN"));
        Assert.Equal("zh-Hant", File("zh-TW"));
        Assert.Equal("zh-Hant", File("zh-HK"));
        Assert.Equal("ja", File("ja-JP"));
        Assert.Equal("ko", File("ko-KR"));
        Assert.Null(File("en-GB"));
        Assert.Null(File("de-DE"));
    }

    /// The files built into the app: they can be read, and a refusal of
    /// the helper with a reason inside comes out without English.
    [Theory, InlineData("zh-Hans"), InlineData("zh-Hant"), InlineData("ja"), InlineData("ko")]
    public void AppsFiles(string language)
    {
        var b = Phrasebook.For(CultureInfo.GetCultureInfo(language));
        Assert.NotEqual("Cancel", b.Text("Cancel"));
        Assert.DoesNotContain(b.Said("Not tunnelled: no tunnel is up"), char.IsAsciiLetter);
        Assert.Contains("Off", b.Said("tunnel id \"Off\" is used twice"));
    }
}
