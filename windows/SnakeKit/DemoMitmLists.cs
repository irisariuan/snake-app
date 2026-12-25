namespace SnakeKit;

public sealed partial class DemoHelper
{
    private static List<MitmList> SampleMitmLists() =>
    [
        new()
        {
            Name = "No Ads in Pages", Source = "https://lists.example.org/pages.txt", Lines = ["# Made by example.org", "drop:news.example/ads", "remove:video.example;text:promoted", "!bank.example.com"],
            Waiting = new() { Lines = ["# Made by example.org", "drop:news.example/ads", "drop:shop.example/track", "!bank.example.com"], Mark = "sample" },
        },
        new() { Name = "Test Servers", Lines = ["test.example", "header:test.example;set:\"X-Test: 1\""] },
    ];

    public Task<MitmListImport> ReadMitmListAsync(string text, CancellationToken ct = default) =>
        Task.FromResult(new MitmListImport { List = new() { Lines = Interception.Lines(text) }, Mark = text.Length.ToString() });
}
