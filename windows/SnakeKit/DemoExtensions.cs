using System.Text.RegularExpressions;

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

    private static readonly string BlockList = """
        // Rule: extension:block-list
        // @storage
        // @shared seen
        // @download list https://lists.example/block.txt every 6h
        // @network api.example.com
        // @network !private.example.com
        function downloaded(d) { storage.set("list", d.body); }
        function connection(c) {
          return c.names.some(n => (storage.get("list") ?? "").split("\n").includes(n));
        }

        """.ReplaceLineEndings("\n");

    /// Of the sample router that can be followed.
    private static readonly string AfterWork = """
        // Rule: extension:after-work
        function connection(c) {
          return c.hour >= 18 && c.names.some(n => n.endsWith("video.example"));
        }

        """.ReplaceLineEndings("\n");

    private static List<ExtensionCode> SampleExtensions() => [new() { Name = "work-hours", Code = WorkHours }, new() { Name = "clean-up", Code = CleanUp }, new() { Name = "block-list", Code = BlockList }];

    /// What was allowed of them: the second one has changed since.
    private readonly Dictionary<string, string> allowed = new() { ["work-hours"] = WorkHours, ["block-list"] = BlockList, ["clean-up"] = CleanUp.Replace("  if (r.url.includes(\"/ads\")) return \"block\";\n", "") };
    private readonly HashSet<string> watching = [];
    private bool logCleared;
    /// What the third one asks for and stored.
    private HashSet<string> doors = ["storage", "download list"];
    private List<ExtensionStorage> stored =
    [
        new() { Area = "own", Size = 2300, Count = 2, Values = [new() { Name = "list", Value = "ads.example\ntracker.example", Cut = true }, new() { Name = "read", Value = "2026-12-24" }] },
        new() { Area = "shared", Name = "seen", Size = 40, Count = 1, Values = [new() { Name = "last", Value = "news.example" }], Holds = ["the sites you visit"] },
    ];

    private static bool IsBlockList(string name) => ExtensionCode.Key(name) == "block-list";

    private List<ExtensionWish> Wishes(string name) => !IsBlockList(name) ? [] :
    [
        .. new ExtensionWish[]
        {
            new() { Door = "storage", Kind = "storage", Text = "Keep its own values on this device" },
            new() { Door = "shared seen", Kind = "shared", Text = "Read and write the shared storage \u201cseen\u201d on this device" },
            new() { Door = "download list", Kind = "download", Text = "Have Snake fetch https://lists.example/block.txt every 6 hours" },
            new() { Door = "network api.example.com", Kind = "network", Text = "Send anything it knows to api.example.com and everything below it" },
            new() { Door = "network !private.example.com", Kind = "except", Text = "Never to private.example.com and everything below it" },
        }.Select(w => { w.Open = doors.Contains(w.Door); return w; }),
    ];

    public Task<List<ExtensionInfo>> ExtensionsAsync(CancellationToken ct = default) => Task.FromResult(cfg.Extensions.Select(x =>
    {
        var was = allowed.GetValueOrDefault(ExtensionCode.Key(x.Name));
        return new ExtensionInfo { Name = x.Name, Code = x.Code, Allowed = was == x.Code, Before = was == x.Code ? null : was, Watch = watching.Contains(ExtensionCode.Key(x.Name)), Wishes = Wishes(x.Name) };
    }).ToList());

    public Task<ShownCode> ShownCodeAsync(string name, CancellationToken ct = default)
    {
        var code = cfg.Extension(name)?.Code ?? throw new HelperException("there is no such extension");
        return Task.FromResult(new ShownCode { Code = code, Lines = CodeLines(code, allowed.GetValueOrDefault(ExtensionCode.Key(name))), Wishes = Wishes(name),
            Watch = watching.Contains(ExtensionCode.Key(name)), Knows = IsBlockList(name) ? [new("sites", name)] : [], Say = IsBlockList(name) ? ["the sites you visit"] : [] });
    }

    public Task<List<ExtensionInfo>> AllowExtensionAsync(string name, string? code, ExtensionGrant? grant = null, CancellationToken ct = default)
    {
        if (code is null) allowed.Remove(ExtensionCode.Key(name));
        else if (cfg.Extension(name)?.Code == code) allowed[ExtensionCode.Key(name)] = code;
        else throw new HelperException("the code of the extension changed meanwhile: look at it again");
        if (code is not null && grant?.Watch == true) watching.Add(ExtensionCode.Key(name));
        else watching.Remove(ExtensionCode.Key(name));
        if (code is not null && IsBlockList(name)) doors = [.. grant?.Open ?? []];
        return ExtensionsAsync(ct);
    }

    public Task<List<ExtensionStorage>> ExtensionStorageAsync(string name, CancellationToken ct = default) => Task.FromResult<List<ExtensionStorage>>(IsBlockList(name) ? [.. stored] : []);

    public Task<List<ExtensionStorage>> EmptyExtensionStorageAsync(string name, string area, CancellationToken ct = default)
    {
        if (IsBlockList(name)) stored = stored.ConvertAll(s => s.Area == area ? s.Emptied() : s);
        return ExtensionStorageAsync(name, ct);
    }

    public Task<List<ExtensionLogLine>> ExtensionLogAsync(string name, CancellationToken ct = default) =>
        Task.FromResult<List<ExtensionLogLine>>(logCleared || ExtensionCode.Key(name) != "work-hours" ? [] : [new() { Time = DateTimeOffset.Now.Date.AddHours(10), Text = "It is 10 o\u2019clock." }]);

    public Task ClearExtensionLogAsync(string name, CancellationToken ct = default)
    {
        logCleared = true;
        return Task.CompletedTask;
    }

    public Task<ExtensionTrial> CheckExtensionAsync(string code, CancellationToken ct = default) =>
        Task.FromResult(new ExtensionTrial { Info = new() { Names = [.. new[] { "connection", "request", "answer", "websocket", "timer" }.Where(f => code.Contains($"function {f}("))] } });

    public Task<ExtensionTrial> TryExtensionAsync(string code, ExtensionSample sample, CancellationToken ct = default) => Task.FromResult(sample.Connection is { } r
        ? new ExtensionTrial
        {
            Said = new() { Yes = true },
            Lines = [.. new[] { "{", "  \"names\": [", $"    \"{r.Name}\"", "  ],", "  \"port\": 443,", "  \"hour\": 10,", "  \"weekday\": 4", "}" }.Select((t, i) => new ShownLine { Number = i + 1, Text = t, Parts = CodeParts(t) })],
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
            .. now[..start].Select((t, i) => new ShownLine { Number = i + 1, Text = t, Parts = CodeParts(t) }),
            .. was[start..^end].Select(t => new ShownLine { Kind = "-", Text = t, Parts = CodeParts(t) }),
            .. now[start..].Select((t, i) => new ShownLine { Kind = start + i < now.Length - end ? "+" : null, Number = start + i + 1, Text = t, Parts = CodeParts(t) }),
        ];
    }

    public Task<CodeColours> ColoursAsync(string text, string type, CancellationToken ct = default) =>
        Task.FromResult(new CodeColours { Parts = type.Length == 0 ? [] : CodeParts(text) });

    private static readonly string[] CodeKinds = ["comment", "string", "word", "call", "number"];

    /// Roughly what the helper says of JavaScript and JSON.
    internal static List<RulePart> CodeParts(string text) =>
        [.. CodeLike().Matches(text).Select(m => new RulePart { Start = m.Index, Len = m.Length, Kind = CodeKinds[Enumerable.Range(0, CodeKinds.Length).First(i => m.Groups[i + 1].Success)] })];

    [GeneratedRegex("""(//.*)|("(?:\\.|[^"\\\n])*")|\b(function|return|if|const|let|true|false|null|delete|new)\b|\b(\w+)(?=\()|\b(\d+)\b""")]
    private static partial Regex CodeLike();
}
