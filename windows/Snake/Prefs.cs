using System.Text.Json;

namespace Snake;

/// The app's own small choices (not the helper's settings), kept in
/// %LOCALAPPDATA%\Snake\app.json. The app is not packaged, so it has
/// no ApplicationData store of its own.
public static class Prefs
{
    private static readonly string File = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Snake", "app.json");
    private static Dictionary<string, bool>? values;

    private static Dictionary<string, bool> Values
    {
        get
        {
            if (values is not null) return values;
            if (System.IO.File.Exists(File))
                try { values = JsonSerializer.Deserialize<Dictionary<string, bool>>(System.IO.File.ReadAllText(File)); }
                catch (Exception) { }
            return values ??= [];
        }
    }

    /// Told the key of each change.
    public static event Action<string>? Changed;

    public static bool Get(string key, bool fallback) => Values.TryGetValue(key, out var v) ? v : fallback;

    public static void Set(string key, bool value)
    {
        Values[key] = value;
        Changed?.Invoke(key);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(File)!);
            System.IO.File.WriteAllText(File, JsonSerializer.Serialize(Values));
        }
        catch (Exception) { }
    }
}
