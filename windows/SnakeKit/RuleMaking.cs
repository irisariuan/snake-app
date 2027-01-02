using System.Text.Json.Serialization;

namespace SnakeKit;

// Rules made from a request of the live traffic, and tried on one
// (snake-core shared/tryrule and shared/parsed/compare.go, snake-hiss sitelist/make.go).
// The helper does both; nothing is sent.

/// What rules, extensions or the person changed of one part of a message.
public sealed class MessageChange
{
    public const string Old = "old", New = "new", Skip = "skip", More = "more";

    public sealed class Line
    {
        /// null: the same on both sides; Old, New; Skip stands for Count lines
        /// that are the same, More for changes left out.
        [JsonPropertyName("kind")] public string? Kind { get; set; }
        [JsonPropertyName("n")] public int Count { get; set; }
        [JsonPropertyName("pieces")] public List<Piece> Pieces { get; set => field = value ?? []; } = [];

        [JsonIgnore] public string Text => string.Concat(Pieces.Select(p => p.Text));

        /// Where the text differs from the other side.
        [JsonIgnore] public IEnumerable<(int Start, int Length)> Marks
        {
            get
            {
                var at = 0;
                foreach (var p in Pieces)
                {
                    if (p.Changed && p.Text.Length > 0) yield return (at, p.Text.Length);
                    at += p.Text.Length;
                }
            }
        }
    }

    public sealed class Piece
    {
        [JsonPropertyName("text")] public string Text { get; set; } = "";
        [JsonPropertyName("changed")] public bool Changed { get; set; }
    }

    /// "request" or "answer".
    [JsonPropertyName("of")] public string Of { get; set; } = "";
    /// "address", "method", "status", "headers" or "body".
    [JsonPropertyName("part")] public string Part { get; set; } = "";
    [JsonPropertyName("lines")] public List<Line> Lines { get; set => field = value ?? []; } = [];
    /// Only the start of the body is known.
    [JsonPropertyName("cut")] public bool Cut { get; set; }

    [JsonIgnore] public string Title => (Of, Part) switch
    {
        (_, "address") => Tr.T("Address"),
        (_, "method") => Tr.T("Method"),
        (_, "status") => Tr.T("Status"),
        ("request", "headers") => Tr.T("Request headers"),
        ("request", _) => Tr.T("Request body"),
        (_, "headers") => Tr.T("Answer headers"),
        _ => Tr.T("Answer body"),
    };
}

/// The form of a rule that is made from a request (snake-hiss sitelist.Make).
public sealed record RuleForm
{
    public const string Block = "block", Change = "change", Fake = "fake";
    public const string Text = "text", Header = "header", Field = "field";

    [JsonPropertyName("do")] public string Kind { get; init; } = Block;
    /// For all of the site, not only this address.
    [JsonPropertyName("whole")] public bool Whole { get; init; }
    /// Only for requests with this one ("": for all).
    [JsonPropertyName("method")] public string Method { get; init; } = "";
    [JsonPropertyName("what")] public string What { get; init; } = Text;
    [JsonPropertyName("in")] public string Direction { get; init; } = ContentRule.Download;
    /// The text, or the field: user.name.
    [JsonPropertyName("find")] public string Find { get; init; } = "";
    /// Of the header.
    [JsonPropertyName("name")] public string Name { get; init; } = "";
    [JsonPropertyName("to")] public string To { get; init; } = "";
    [JsonPropertyName("remove")] public bool Remove { get; init; }

    /// What it changes is not named yet.
    [JsonIgnore] public bool IsIncomplete => Kind == Change && (What == Header ? Name : Find).Length == 0;

    public static readonly string[] Kinds = [Block, Change, Fake];
    public static readonly string[] Whats = [Text, Header, Field];

    public static string KindText(string k) => k switch { Block => Tr.T("Block"), Change => Tr.T("Change"), Fake => Tr.T("Fake"), _ => k };

    public static string WhatText(string w) => w switch { Text => Tr.T("A text"), Header => Tr.T("A header"), Field => Tr.T("A JSON field"), _ => w };
}

/// A rule made from a request (tryrule.Made).
public sealed class MadeRule
{
    [JsonPropertyName("line")] public string? Line { get; set; }
    [JsonPropertyName("warning")] public string? Warning { get; set; }
    /// What is wrong with the form.
    [JsonPropertyName("error")] public string? Error { get; set; }
    /// A line cannot say the address exactly: it takes more than that.
    [JsonPropertyName("wider")] public bool Wider { get; set; }
    /// The form of a fake: line, with the site's answer in it.
    [JsonPropertyName("fake")] public FakeResponse? Fake { get; set; }
}

/// What rules would have done with a request (tryrule.Result).
public sealed class RuleTrial
{
    public sealed class Line
    {
        [JsonPropertyName("state")] public string State { get; set; } = "";
        [JsonPropertyName("count")] public int Count { get; set; }
        [JsonPropertyName("error")] public string? Error { get; set; }

        /// "Matches", "Is for other requests".
        [JsonIgnore] public string Words => State switch
        {
            "matched" => Count > 1 ? Tr.F($"Matches {Count} times") : Tr.T("Matches"),
            "none" => Tr.T("Is for this request, but does not find its text"),
            "unreached" => Tr.T("Not reached: another rule came first"),
            "other" => Tr.T("Is for other requests"),
            "other_app" => Tr.T("Is for other apps"),
            "opens" => Tr.T("Has Snake open this site"),
            "leaves" => Tr.T("Leaves this site alone"),
            "untried" => Tr.T("Cannot be tested here"),
            "wrong" => string.IsNullOrEmpty(Error) ? Tr.T("Cannot be read") : Tr.Said(Error),
            _ => State,
        };

        /// It is about this request, or needs a look.
        [JsonIgnore] public bool Counts => State is not ("other" or "other_app" or "blank");
        [JsonIgnore] public bool IsWrong => State == "wrong";
    }

    [JsonPropertyName("lines")] public List<Line> Lines { get; set => field = value ?? []; } = [];
    [JsonPropertyName("content")] public List<Line> Content { get; set => field = value ?? []; } = [];
    [JsonPropertyName("opened")] public bool Opened { get; set; }
    [JsonPropertyName("blocked")] public string? Blocked { get; set; }
    [JsonPropertyName("faked")] public bool Faked { get; set; }
    [JsonPropertyName("changes")] public List<MessageChange> Changes { get; set => field = value ?? []; } = [];
    /// What is known of the bodies: null for all, "cut", "missing", "other".
    [JsonPropertyName("request")] public string? Request { get; set; }
    [JsonPropertyName("answer")] public string? Answer { get; set; }
    [JsonPropertyName("no_answer")] public bool NoAnswer { get; set; }
    /// The rules write more than is tried.
    [JsonPropertyName("long")] public bool Long { get; set; }

    [JsonIgnore] public bool IsBlocked => !string.IsNullOrEmpty(Blocked);

    /// What would have become of the request, in a sentence.
    [JsonIgnore] public string Outcome =>
        !Opened ? Tr.T("Snake would not open this site: no rule here lists it.")
        : Blocked == ContentRule.Upload ? Tr.T("The request would be blocked.")
        : IsBlocked ? Tr.T("The answer would be blocked.")
        : Faked ? Tr.T("Snake would answer in place of the site.")
        : Changes.Count == 0 ? Tr.T("Nothing would change.") : Tr.T("This would change:");

    /// What it does not say.
    [JsonIgnore] public List<string> Notes
    {
        get
        {
            var notes = new List<string>();
            if (NoAnswer && Blocked != ContentRule.Upload && !Faked) notes.Add(Tr.T("There is no answer from the site, so only the request was tested."));
            if (Request == "missing" || Answer == "missing") notes.Add(Tr.T("A body was not kept, so rules that look into it find nothing here."));
            if (Request == "cut" || Answer == "cut") notes.Add(Tr.T("Only the start of a body was kept, so only that was tested."));
            if (Long) notes.Add(Tr.T("These rules make the body much longer. Only a part of that was tested."));
            if (Lines.Concat(Content).Any(l => l.State == "untried")) notes.Add(Tr.T("Extensions and rules for WebSocket messages are not tested."));
            return notes;
        }
    }
}

public static partial class RuleMaking
{
    /// The feature of a helper that makes and tries rules, and says what they
    /// changed.
    public const string Feature = "mitm_try";
    /// "*" alone on a line of the MITM tab is the sites in the policy's rules.
    public const string Stars = "named_stars";
    public static bool IsLoneStar(string line) => System.Text.RegularExpressions.Regex.IsMatch(line, @"^\s*\*(\s*|\s+#.*)$");

    /// The lines with a new one. The first fake: line that fits a request
    /// answers it, so a new one goes before the others. A line in version 2
    /// comes with "@rules 2" before it, which stands once. at: where it is now.
    public static List<string> Adding(string line, List<string> lines, out int at)
    {
        if (!Hiss.Is(line))
        {
            at = FakeLines.All(line).Count == 0 ? lines.Count : 0;
            return [.. lines[..at], line, .. lines[at..]];
        }
        // There the order says nothing.
        if (Hiss.IsNewer(lines)) return Hiss.WithMitm(lines, Hiss.Lines(Hiss.WithoutHeader(line)), out at);
        var all = lines.ToList();
        while (all.Count > 0 && string.IsNullOrWhiteSpace(all[^1])) all.RemoveAt(all.Count - 1);
        if (all.Count == 0) all.Add(Hiss.Header);
        at = HissFake().IsMatch(line) ? all.FindIndex(l => !string.IsNullOrWhiteSpace(l)) + 1 : all.Count;
        all.InsertRange(at, Hiss.Lines(Hiss.WithoutHeader(line)));
        return all;
    }

    [System.Text.RegularExpressions.GeneratedRegex(@"->\s*fake\s*\(")]
    private static partial System.Text.RegularExpressions.Regex HissFake();

    /// Rules that wait for a yes go on waiting, and this one with them.
    /// The line has to be in the policy's version (Fits).
    public static void AddRule(this ClientConfig c, string line, int policy)
    {
        if (c.Policies.Find(p => p.Id == policy) is not { } p) return;
        var all = Adding(line, p.MitmText(), out _);
        if (p.InOneText()) p.Domains = all;
        else p.Mitm = all;
        p.SettleVersion();
    }

    /// A line is in the version of the policy it goes to.
    public static bool Fits(string line, Policy p) => Hiss.Is(line) == p.IsInHiss();
}
