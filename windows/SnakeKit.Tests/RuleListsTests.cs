using System.Text;
using Xunit;

namespace SnakeKit.Tests;

public class RuleListsTests
{
    [Fact]
    public void ReadsTheHelpersAnswer()
    {
        const string json = """{"list":{"name":"","domains":["a.example","# c"],"asns":[9]},"left_out":[{"line":3,"text":"<p>","error":"not a rule"}],"left_out_count":5,"converted":1}""";
        var got = Json.Read<RuleListImport>(json);
        Assert.Equal(2, got.List.Count());
        Assert.Equal("5 lines are no rules and were left out.\nLine 3: not a rule\nand 4 more", got.Note);
        Assert.Null(new RuleListImport().Note);
        var list = got.ToList("ads", "https://a.example/ads.txt");
        Assert.Equal(("ads", "a.example"), (list.Name, list.Site()));
        // A file's own address counts only when a download may use it.
        Assert.Null(new RuleListImport { List = new() { Source = "http://b.example/x" } }.ToList("ads").Source);
        Assert.Equal("https://b.example/x", new RuleListImport { List = new() { Source = "https://b.example/x" } }.ToList("ads").Source);
    }

    [Fact]
    public void EditsAsText()
    {
        var list = new RuleList { Name = "x" };
        Assert.Null(list.SetText("# who made it\na.example\nif:b.example;\nthen:route:c.example\n\nasn:AS5\nasn:5\n192.0.2.0/24\n"));
        Assert.Equal(["# who made it", "a.example", "if:b.example;", "then:route:c.example"], list.Domains);
        Assert.Equal([5], list.Asns);
        Assert.Equal(["192.0.2.0/24"], list.Cidrs);
        Assert.Equal(5, list.Count());
        var was = Json.Write(list);
        Assert.Null(list.SetText(list.Text()));
        Assert.Equal(was, Json.Write(list));
        Assert.StartsWith("line 1: ", list.SetText("asn:x"));
        Assert.StartsWith("line 2: ", list.SetText("a.example\ncidr:nowhere"));
        Assert.Equal("line 2: apps go in the policy, not in a list", list.SetText("a.example\napp:C:\\a.exe"));
        Assert.Equal(was, Json.Write(list));
        Assert.Equal("a-b", new RuleList { Name = "a/b" }.FileName());
    }

    private static ClientConfig Config() => new()
    {
        RuleLists = [new() { Name = "Ads" }, new() { Name = "Video" }],
        Policies = [new() { Id = 1, Name = "P", Lists = ["Video", "Ads"] }],
    };

    [Fact]
    public void SavesAndRenames()
    {
        var c = Config();
        Assert.Null(c.SaveList(new() { Name = " Trackers " }, "Ads"));
        Assert.Equal(["Trackers", "Video"], c.RuleLists.Select(l => l.Name));
        Assert.Equal(["Video", "Trackers"], c.Policies[0].Lists);
        var was = Json.Write(c);
        Assert.NotNull(c.SaveList(new() { Name = "Video" }, "Trackers"));
        Assert.NotNull(c.SaveList(new() { Name = " " }, null));
        Assert.NotNull(c.SaveList(new() { Name = "H", Source = "http://a.example/x" }, null));
        Assert.Equal(was, Json.Write(c));
        Assert.Null(c.SaveList(new() { Name = "New", Source = " " }, null));
        Assert.Null(c.RuleLists[2].Source);
    }

    [Fact]
    public void AUsedListStaysAndKeepsARule()
    {
        var c = Config();
        Assert.False(c.RemoveList("Ads"));
        Assert.Null(c.SaveList(new() { Name = "Ads", Domains = ["a.example"] }, "Ads"));
        RuleList Empty() => new() { Name = "Ads", Domains = ["# a.example"] };
        Assert.Contains("\u201cP\u201d", c.SaveList(Empty(), "Ads"));
        c.RefreshList(c.RuleLists[0], new() { List = Empty() }, out var problem);
        Assert.NotNull(problem);
        Assert.Equal(["a.example"], c.RuleLists[0].Domains);
        c.Policies.Clear();
        Assert.Null(c.SaveList(Empty(), "Ads"));
        Assert.True(c.RemoveList("Ads"));
        Assert.Equal(["Video"], c.RuleLists.Select(l => l.Name));
    }

    [Fact]
    public void ARefreshKeepsNameAndAddress()
    {
        var c = Config();
        c.RuleLists[0].Source = "https://a.example/ads.txt";
        var was = c.Copy().RuleLists[0];
        RuleListImport New(params string[] rules) => new() { List = new() { Name = "Other", Source = "https://elsewhere.example/", Domains = [.. rules] } };
        Assert.Equal(RuleListRefresh.Changed, c.RefreshList(was, New("b.example"), out _));
        var now = c.RuleLists[0];
        Assert.Equal(("Ads", "https://a.example/ads.txt", "b.example"), (now.Name, now.Source, now.Domains[0]));
        // Changed since the download began, or gone.
        Assert.Equal(RuleListRefresh.OtherList, c.RefreshList(was, New("b.example"), out _));
        Assert.Equal(RuleListRefresh.Same, c.RefreshList(now, New("b.example"), out _));
        // A rule of several lines is the same in one entry.
        now.Domains = ["if:a.example;", "then:route:b.example"];
        Assert.Equal(RuleListRefresh.Same, c.RefreshList(now, New("if:a.example;\nthen:route:b.example"), out _));
    }

    [Fact]
    public void DownloadsOnlyOverHttps()
    {
        foreach (var no in new[] { null, "", "http://a.example/x", "a.example/x", "file:///c:/x" }) Assert.Null(RuleListDownload.Address(no));
        var url = RuleListDownload.Address(" https://a.example/lists/ads.txt ")!;
        Assert.Equal("ads", RuleListDownload.NameOf(url));
        Assert.Equal("a.example", RuleListDownload.NameOf(new Uri("https://a.example/")));
        Assert.Equal("https://a.example/new.txt", RuleListDownload.Redirect(url, new Uri("/new.txt", UriKind.Relative)).ToString());
        Assert.Equal("https://b.example/", RuleListDownload.Redirect(url, new Uri("https://b.example/")).ToString());
        foreach (var to in new[] { new Uri("http://a.example/"), new Uri("file:///c:/x"), null })
            Assert.Throws<IOException>(() => RuleListDownload.Redirect(url, to));
    }

    [Fact]
    public void TakesOnlyText()
    {
        Assert.Equal("a\u00e9", RuleListDownload.Text(Encoding.UTF8.GetBytes("\ufeffa\u00e9")));
        Assert.Throws<IOException>(() => RuleListDownload.Text([0xC3, 0x28]));
        Assert.Throws<IOException>(() => RuleListDownload.Text(new byte[RuleListDownload.MaxBytes + 1]));
    }

    [Fact]
    public async Task AFileMayBeOfAnotherFormat()
    {
        var got = await new DemoHelper().ReadListAsync("@name Ads\n||ads.example^\n");
        Assert.Equal(("Ads", "ads.example"), (got.List.Name, got.List.Domains[0]));
    }
}
