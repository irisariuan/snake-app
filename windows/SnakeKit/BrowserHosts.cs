using System.Text.Encodings.Web;
using System.Text.Json;

namespace SnakeKit;

/// A browser whose extension starts the snake program ("native messaging").
/// It does so only when a key of the person's account names a file that
/// names the program and the extension: "Allow this browser" writes both,
/// and takes them away.
/// https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging
/// https://developer.mozilla.org/docs/Mozilla/Add-ons/WebExtensions/Native_manifests
public sealed record HostBrowser(string Name, string Key, string List, params string[] Extensions)
{
    public const string Host = "com.ariuan.snake";

    /// The extensions' ids: browser/chrome-key.txt gives Chrome's first one,
    /// for the unpacked extension, the Chrome Web Store gave the second, and
    /// browser/src/manifest.json has Firefox's.
    public static readonly IReadOnlyList<HostBrowser> All =
    [
        new("Chrome", @"Software\Google\Chrome\NativeMessagingHosts\" + Host, "allowed_origins",
            "chrome-extension://bmhhbcfmckkhlgfnnobenpkljklacjec/", "chrome-extension://bkbgmdopoafplhgkdnkjbgpejbajccko/"),
        new("Firefox", @"Software\Mozilla\NativeMessagingHosts\" + Host, "allowed_extensions", "snake@ariuan.com"),
    ];
}

/// Allows and forbids browsers.
/// - folder: where the files go.
/// - read, write, remove: a key's default value under HKEY_CURRENT_USER.
public sealed class BrowserHosts(string folder, Func<string, string?> read, Action<string, string> write, Action<string> remove)
{
    private static readonly JsonSerializerOptions Written = new() { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    private string FileOf(HostBrowser b) => Path.Combine(folder, $"browser-{b.Name.ToLowerInvariant()}.json");

    private static string Manifest(HostBrowser b, string tool) => JsonSerializer.Serialize(new Dictionary<string, object>
    {
        ["name"] = HostBrowser.Host, ["description"] = "Snake", ["path"] = tool, ["type"] = "stdio", [b.List] = b.Extensions,
    }, Written);

    public bool Allowed(HostBrowser b) => read(b.Key) is not null;

    public void Allow(HostBrowser b, string tool)
    {
        Directory.CreateDirectory(folder);
        File.WriteAllText(FileOf(b), Manifest(b, tool));
        write(b.Key, FileOf(b)); // last: the key never names a file that is not there
    }

    public void Forbid(HostBrowser b)
    {
        remove(b.Key);
        File.Delete(FileOf(b));
    }

    /// The app was moved or updated: allowed browsers find the program where it is now.
    public void Renew(string tool)
    {
        foreach (var b in HostBrowser.All)
        {
            if (!Allowed(b)) continue;
            var same = read(b.Key) == FileOf(b) && File.Exists(FileOf(b)) && File.ReadAllText(FileOf(b)) == Manifest(b, tool);
            if (!same) Allow(b, tool);
        }
    }
}
