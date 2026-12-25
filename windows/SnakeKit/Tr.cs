using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace SnakeKit;

/// The app's words in the reader's language (Chinese, Korean, Japanese).
///
/// The code holds the English text; i18n/phrases.py collects it, and the
/// translations are in i18n/*.json, one file per language for every
/// Snake app. The script writes SnakeKit/Phrases/*.json from them, which
/// are built into this library.
///
/// - Tr.T("Cancel"): a text the app words itself.
/// - Tr.F($"Delete {name}?"): the same with values in it. (T would get
///   the finished sentence, which no translation has: the compiler
///   makes a string of $"…" wherever it may.)
/// - Tr.Said(text): a text the helper worded, which arrives in English.
///
/// A text without a translation shows in English.
public static class Tr
{
    /// The language Windows shows its own windows in, read once: a
    /// change of it takes a new sign-in.
    private static readonly Phrasebook current = Phrasebook.For(CultureInfo.CurrentUICulture);

    public static string T(string text) => current.Text(text);
    public static string F(FormattableString text) => current.Text(text);
    public static string Said(string text) => current.Said(text);
}

/// The translations of one language.
public sealed partial class Phrasebook
{
    private readonly Dictionary<string, string> app;
    private readonly Dictionary<string, string> core;
    /// The helper's texts with values in them, the most telling first.
    private readonly List<(string[] Parts, string Text)> patterns;
    /// What Said found before: the lists ask for the same few texts again and again.
    private readonly Dictionary<string, string> found = [];

    public Phrasebook(Dictionary<string, string>? app = null, Dictionary<string, string>? core = null)
    {
        this.app = app ?? [];
        this.core = core ?? [];
        patterns = [.. this.core.Select(e => (Parts: PartsOf(e.Key), Text: e.Value)).Where(p => p.Parts.Length > 1)
            .OrderByDescending(p => p.Parts.Sum(x => x.Length)).ThenBy(p => p.Text, StringComparer.Ordinal)];
    }

    /// The name of the file for a language, or null for English and every other one.
    public static string? FileFor(CultureInfo culture)
    {
        // zh-TW, zh-HK and zh-MO have zh-Hant above them, zh-CN and zh-SG zh-Hans.
        for (var c = culture; c.Name.Length > 0; c = c.Parent)
        {
            if (c.Name is "zh-Hans" or "zh-Hant" or "ja" or "ko") return c.Name;
            if (c.Name is "zh-CHT") return "zh-Hant";
        }
        return culture.TwoLetterISOLanguageName == "zh" ? "zh-Hans" : null;
    }

    public static Phrasebook For(CultureInfo culture)
    {
        if (FileFor(culture) is not { } name) return new();
        using var file = Assembly.GetExecutingAssembly().GetManifestResourceStream($"Phrases.{name}.json");
        return file is null ? new() : Read(file);
    }

    /// A phrases file as i18n/phrases.py writes it.
    public static Phrasebook Read(Stream json)
    {
        using var file = JsonDocument.Parse(json);
        Dictionary<string, string> Map(string name) =>
            file.RootElement.GetProperty(name).EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString() ?? "");
        return new(Map("app"), Map("core"));
    }

    public string Text(string key) => app.GetValueOrDefault(key, key);

    public string Text(FormattableString text)
    {
        // "{0:0.0} s" is "{0} s" for the translators, and the value is
        // written the way the code asks for.
        var values = new List<string>();
        var key = Hole().Replace(text.Format, m =>
        {
            values.Add(string.Format(CultureInfo.CurrentCulture, m.Value, text.GetArguments()));
            return $"{{{values.Count - 1}}}";
        }).Replace("{{", "{").Replace("}}", "}");
        return Fill(Text(key), values);
    }

    public string Said(string text)
    {
        if (core.Count == 0 || text.Length == 0) return text;
        lock (found)
        {
            if (found.TryGetValue(text, out var known)) return known;
            var words = Translated(text, 0);
            if (found.Count >= 500) found.Clear();
            return found[text] = words;
        }
    }

    /// The helper puts reasons inside reasons, so the values are looked
    /// up too; not one in quotes, which is a name somebody gave.
    /// "a is not connected; b is still connecting": every reason by itself.
    /// Null when one of them is not the helper's, or there is only one.
    private string? Several(string text, int depth)
    {
        var reasons = Reasons(text);
        if (reasons.Count < 2 || !core.TryGetValue("{0}; {1}", out var joined)) return null;
        if (!reasons.All(r => core.ContainsKey(r) || patterns.Any(p => p.Parts.Any(x => x.Any(char.IsLetter)) && Match(r, p.Parts) is not null))) return null;
        var between = joined.Replace("{0}", "").Replace("{1}", "");
        return string.Join(between, reasons.Select(r => Translated(r, depth + 1)));
    }

    /// Splits at "; ", but not in brackets.
    private static List<string> Reasons(string text)
    {
        if (!text.Contains("; ")) return [text];
        List<string> all = [];
        var (from, open) = (0, 0);
        for (var i = 0; i < text.Length; i++)
        {
            if (text[i] == '(') open++;
            else if (text[i] == ')') open--;
            else if (open == 0 && i > from && text[i] == ' ' && text[i - 1] == ';')
            {
                all.Add(text[from..(i - 1)]);
                from = i + 1;
            }
        }
        all.Add(text[from..]);
        return all;
    }

    private string Translated(string text, int depth)
    {
        if (core.TryGetValue(text, out var whole)) return whole;
        if (depth >= 4) return text;
        if (Several(text, depth) is { } list) return list;
        foreach (var p in patterns)
        {
            if (Match(text, p.Parts) is { } values)
            {
                List<string> words = [.. values.Select((v, i) => Named(p.Parts[i], p.Parts[i + 1]) ? v : Translated(v, depth + 1))];
                // "{0}: {1}" fits any text with a colon. When it finds
                // nothing to translate, the text is not the helper's: a
                // name, or one of the app's own that is translated already.
                return words.SequenceEqual(values) && !p.Parts.Any(x => x.Any(char.IsLetter)) ? text : Fill(p.Text, words);
            }
        }
        return text;
    }

    private static bool Named(string before, string after) =>
        before.Length > 0 && after.Length > 0 && before[^1] is '"' or '\u201c' && after[0] is '"' or '\u201d';

    /// "Paused {0} by {1}" as ["Paused ", " by ", ""].
    public static string[] PartsOf(string key) => Slot().Split(key);

    /// The values that make the parts this text, or null. Each value is
    /// as short as it can be, and none is empty.
    public static List<string>? Match(string text, string[] parts)
    {
        var (first, last) = (parts[0], parts[^1]);
        if (text.Length <= first.Length + last.Length || !text.StartsWith(first, StringComparison.Ordinal)
            || !text.EndsWith(last, StringComparison.Ordinal)) return null;
        var end = text.Length - last.Length;
        var from = first.Length;
        var values = new List<string>();
        foreach (var part in parts[1..^1])
        {
            var at = text.IndexOf(part, from + 1, StringComparison.Ordinal);
            if (at < 0 || at + part.Length >= end) return null;
            values.Add(text[from..at]);
            from = at + part.Length;
        }
        values.Add(text[from..end]);
        return values;
    }

    /// Puts the values in. A translation may use them in another order, or leave one out.
    public static string Fill(string text, List<string> values) =>
        Slot().Replace(text, m => int.Parse(m.Value.AsSpan(1, m.Length - 2), CultureInfo.InvariantCulture) is var n && n < values.Count ? values[n] : m.Value);

    [GeneratedRegex(@"\{\d+\}", RegexOptions.CultureInvariant)]
    private static partial Regex Slot();

    /// A value's place in a FormattableString: {0}, {1:0.0}, {2,5}.
    [GeneratedRegex(@"(?<!\{)\{\d+(?:,-?\d+)?(?::[^{}]*)?\}", RegexOptions.CultureInvariant)]
    private static partial Regex Hole();
}
