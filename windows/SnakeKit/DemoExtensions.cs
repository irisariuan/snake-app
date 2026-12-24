namespace SnakeKit;

/// Sample answers about extensions: nothing runs.
public sealed partial class DemoHelper
{
    private static readonly string WorkHours = """
        // Rule: extension:work-hours
        function connection(c) {
          return c.weekday > 0 && c.weekday < 6 && c.hour >= 9 && c.hour < 17;
        }

        """.ReplaceLineEndings("\n");
    private static readonly string CleanUp = """
        // MITM rule: extension:news.example;run:clean-up
        function request(r) {
          delete r.headers["x-tracking"];
          if (r.url.includes("/ads")) return "block";
        }

        """.ReplaceLineEndings("\n");

    /// Of the sample router that can be followed.
    private static readonly string AfterWork = """
        // Rule: extension:after-work
        function connection(c) {
          return c.hour >= 18 && c.names.some(n => n.endsWith("video.example"));
        }

        """.ReplaceLineEndings("\n");

    private static List<ExtensionCode> SampleExtensions() => [new() { Name = "work-hours", Code = WorkHours }, new() { Name = "clean-up", Code = CleanUp }];

    /// What was allowed of them: the second one has changed since.
    private readonly Dictionary<string, string> allowed = new() { ["work-hours"] = WorkHours, ["clean-up"] = CleanUp.Replace("  if (r.url.includes(\"/ads\")) return \"block\";\n", "") };
    private bool logCleared;

    public Task<List<ExtensionInfo>> ExtensionsAsync(CancellationToken ct = default) => Task.FromResult(cfg.Extensions.Select(x =>
    {
        var was = allowed.GetValueOrDefault(ExtensionCode.Key(x.Name));
        return new ExtensionInfo { Name = x.Name, Code = x.Code, Allowed = was == x.Code, Before = was == x.Code ? null : was };
    }).ToList());

    public Task<ShownCode> ShownCodeAsync(string name, CancellationToken ct = default)
    {
        var code = cfg.Extension(name)?.Code ?? throw new HelperException("there is no such extension");
        return Task.FromResult(new ShownCode { Code = code, Lines = CodeLines(code, allowed.GetValueOrDefault(ExtensionCode.Key(name))) });
    }

    public Task<List<ExtensionInfo>> AllowExtensionAsync(string name, string? code, CancellationToken ct = default)
    {
        if (code is null) allowed.Remove(ExtensionCode.Key(name));
        else if (cfg.Extension(name)?.Code == code) allowed[ExtensionCode.Key(name)] = code;
        else throw new HelperException("the code of the extension changed meanwhile: look at it again");
        return ExtensionsAsync(ct);
    }

    public Task<List<ExtensionLogLine>> ExtensionLogAsync(string name, CancellationToken ct = default) =>
        Task.FromResult<List<ExtensionLogLine>>(logCleared || ExtensionCode.Key(name) != "work-hours" ? [] : [new() { Time = DateTimeOffset.Now.Date.AddHours(10), Text = "It is 10 o\u2019clock." }]);

    public Task ClearExtensionLogAsync(string name, CancellationToken ct = default)
    {
        logCleared = true;
        return Task.CompletedTask;
    }

    public Task<ExtensionTrial> CheckExtensionAsync(string code, CancellationToken ct = default) =>
        Task.FromResult(new ExtensionTrial { Info = new() { Names = [.. new[] { "connection", "request", "answer" }.Where(f => code.Contains($"function {f}("))] } });

    public Task<ExtensionTrial> TryExtensionAsync(string code, ExtensionSample sample, CancellationToken ct = default) => Task.FromResult(sample.Connection is { } r
        ? new ExtensionTrial
        {
            Said = new() { Yes = true },
            Lines = [.. new[] { "{", "  \"names\": [", $"    \"{r.Name}\"", "  ],", "  \"port\": 443,", "  \"hour\": 10,", "  \"weekday\": 4", "}" }.Select((t, i) => new ShownLine { Number = i + 1, Text = t })],
        }
        : new ExtensionTrial
        {
            Did = new(),
            Lines = [new() { Number = 1, Text = "GET https://news.example/api/front?page=1&lang=en" }, new() { Number = 2, Text = "accept: application/json" }, new() { Kind = "-", Text = "x-tracking: 7f3a" }],
        });

    /// Not as good as the helper: all between the first and the last change.
    private static List<ShownLine> CodeLines(string code, string? before)
    {
        var now = code.Split('\n');
        var was = before?.Split('\n') ?? now;
        var start = now.Zip(was).TakeWhile(x => x.First == x.Second).Count();
        var end = Math.Min(now.Reverse().Zip(was.Reverse()).TakeWhile(x => x.First == x.Second).Count(), Math.Min(now.Length, was.Length) - start);
        return
        [
            .. now[..start].Select((t, i) => new ShownLine { Number = i + 1, Text = t }),
            .. was[start..^end].Select(t => new ShownLine { Kind = "-", Text = t }),
            .. now[start..].Select((t, i) => new ShownLine { Kind = start + i < now.Length - end ? "+" : null, Number = start + i + 1, Text = t }),
        ];
    }
}
