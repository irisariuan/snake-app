using System.IO.Compression;
using System.Net;
using System.Net.Http.Headers;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using SnakeKit;
using Tr = SnakeKit.Tr;

namespace Snake;

/// Keeps a downloaded Snake up to date: looks once a day for a newer
/// version on GitHub, and, when the person presses Update, downloads it,
/// checks it and puts it in this app's place.
///
/// Windows does not know who made the app (it has no certificate), so each
/// release carries a signature of its own (AppRelease.IsSigned). Where the
/// file was downloaded from proves nothing.
///
/// On the window's thread.
public sealed class AppUpdater
{
    /// null in an app that was built by hand, or without the key.
    public static AppUpdater? Shared { get; private set; }

    public enum Doing { Nothing, Looking, Downloading, Installing }

    /// This app's own number.
    public string Mine { get; }
    public AppRelease? Newest { get; private set; }
    public DateTimeOffset? Checked { get; private set; }
    public Doing Now { get; private set; }
    /// How much is downloaded, 0 to 100.
    public int Done { get; private set; }
    /// What went wrong with the last thing the person asked for.
    public string? Problem { get; private set; }
    /// Downloaded and checked; Install is next.
    public bool IsReady => ready is { } r && r.Release == Offered;
    public AppRelease? Offered => Newest is { } n && AppRelease.IsNewer(n.Number, Mine) ? n : null;

    public event Action? Changed;

    private sealed record Ready(AppRelease Release, UpdateFolder Folder, string App, int Files);
    private Ready? ready;

    private const string LooksKey = "lookForUpdates";
    private readonly string key;
    private static readonly string App = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
    /// In the app's folder: files can only be moved on one drive.
    private static readonly string Work = Path.Combine(App, "Snake-update.tmp");
    private static readonly string Known = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Snake", "update.json");
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? timer;

    private sealed record Last(DateTimeOffset Checked, string? Number, long Size);

    private AppUpdater(string mine, string key)
    {
        (Mine, this.key) = (mine, key);
        try
        {
            if (JsonSerializer.Deserialize<Last>(File.ReadAllText(Known)) is { } last)
                (Checked, Newest) = (last.Checked, AppRelease.IsNumber(last.Number) ? new(last.Number!, last.Size) : null);
        }
        catch (Exception) { }
    }

    /// Looks by itself once a day: on unless the person turned it off.
    public static bool Looks
    {
        get => Prefs.Get(LooksKey, true);
        set => Prefs.Set(LooksKey, value);
    }

    /// Once, when the window opens.
    public static void Start()
    {
        var mine = Assembly.GetExecutingAssembly().GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(a => a.Key == "SnakeBuild")?.Value;
        // Only this one is published.
        if (Shared is not null || RuntimeInformation.ProcessArchitecture != Architecture.X64 || !AppRelease.IsNumber(mine) || AppRelease.Key is not { } key) return;
        Shared = new(mine!, key);
        _ = Tidy();
        // Not at once: routing starts first after a sign-in.
        Shared.timer = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread().CreateTimer();
        Shared.timer.Interval = TimeSpan.FromMinutes(1);
        Shared.timer.Tick += (t, _) =>
        {
            t.Interval = TimeSpan.FromHours(1);
            // Also when the clock was set back.
            if (Looks && (Shared.Checked is not { } at || DateTimeOffset.Now - at is var ago && (ago < TimeSpan.Zero || ago > TimeSpan.FromDays(1)))) _ = Shared.Look(false);
        };
        Shared.timer.Start();
    }

    /// The old files of the last update. The app that used them may still be closing.
    private static async Task Tidy()
    {
        for (var i = 0; i < 20; i++)
        {
            try { if (await Task.Run(() => UpdateFolder.Tidy(Work))) return; }
            catch (Exception) { }
            await Task.Delay(1000);
        }
    }

    /// What is downloaded is not used any more.
    private void Drop()
    {
        ready?.Folder.Dispose();
        ready = null;
        _ = Tidy();
    }

    private void Set(Doing now, string? problem)
    {
        (Now, Problem) = (now, problem);
        Changed?.Invoke();
    }

    /// asked: the person did, and hears why it failed.
    public async Task Look(bool asked = true)
    {
        if (Now != Doing.Nothing) return;
        var problem = asked ? null : Problem;
        Set(Doing.Looking, problem);
        try
        {
            using var client = Client();
            var found = AppRelease.Newest(System.Text.Encoding.UTF8.GetString(await Small(client, AppRelease.List, 4 << 20)));
            (Newest, Checked) = (found, DateTimeOffset.Now);
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(Known)!);
                File.WriteAllText(Known, JsonSerializer.Serialize(new Last(Checked.Value, found?.Number, found?.Size ?? 0)));
            }
            catch (Exception) { }
        }
        catch (Exception e) { if (asked) problem = Words(e); }
        Set(Doing.Nothing, problem);
    }

    /// Downloads and checks the newest version, unless it is there already. False when it failed (Problem says why).
    public async Task<bool> Fetch()
    {
        if (Now != Doing.Nothing || Offered is not { } release) return false;
        if (IsReady)
        {
            Set(Doing.Installing, null);
            return true;
        }
        if (ready is not null) Drop();
        Done = 0;
        Set(Doing.Downloading, null);
        try
        {
            var progress = new Progress<int>(p => { if (p > Done) { Done = p; Changed?.Invoke(); } });
            ready = await Task.Run(() => Fetch(release, key, progress));
            Set(Doing.Installing, null);
            return true;
        }
        catch (Exception e)
        {
            _ = Tidy();
            Set(Doing.Nothing, Words(e));
            return false;
        }
    }

    private static async Task<Ready> Fetch(AppRelease release, string key, IProgress<int> progress)
    {
        UpdateFolder folder;
        try { folder = new(Work); }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException)
        {
            throw new InvalidOperationException(Tr.T("Snake cannot replace itself in this folder. Move the folder to a place you can write to, or close other programs that use it, then try again."));
        }
        try { return await Fetch(release, key, folder, progress); }
        catch
        {
            folder.Dispose();
            throw;
        }
    }

    private static async Task<Ready> Fetch(AppRelease release, string key, UpdateFolder folder, IProgress<int> progress)
    {
        using var client = Client();
        var signature = await Small(client, release.Signature, 1024);
        // Nobody else can write to it until it is unpacked.
        await using var zip = new FileStream(folder.Zip, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None, 1 << 16, FileOptions.DeleteOnClose | FileOptions.Asynchronous);
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        using (var answer = await Ask(client, release.Download))
        await using (var from = await answer.Content.ReadAsStreamAsync())
        {
            var part = new byte[1 << 16];
            for (int n; (n = await Read(from, part)) > 0;)
            {
                if (zip.Length + n > release.Size) break;
                hash.AppendData(part, 0, n);
                await zip.WriteAsync(part.AsMemory(0, n));
                progress.Report((int)(zip.Length * 100 / release.Size));
            }
        }
        if (zip.Length != release.Size) throw new InvalidOperationException(Tr.T("The download is not complete. Try again."));
        if (!AppRelease.IsSigned(key, release.Number, hash.GetHashAndReset(), signature))
            throw new InvalidOperationException(Tr.T("The update is not signed by the developer of this app, so it was not installed."));
        zip.Position = 0;
        int count;
        using (var files = new ZipArchive(zip, ZipArchiveMode.Read, leaveOpen: true))
        {
            files.ExtractToDirectory(folder.New);
            count = files.Entries.Count(e => e.Name != "" && e.FullName.Replace('\\', '/').StartsWith("Snake/"));
        }
        var app = Path.Combine(folder.New, "Snake");
        if (!File.Exists(Path.Combine(app, "Snake.exe"))) throw new InvalidOperationException(Tr.T("The update could not be opened."));
        return new(release, folder, app, count);
    }

    /// Puts the downloaded files in the place of this app's own, and starts
    /// the new app. Right after it this copy has to end. Returns what went
    /// wrong: then everything is as before, or it says what is not.
    public string? Install(string args)
    {
        if (ready is not { } r) return Tr.T("The update could not be opened.");
        // Ready before the files change: what this copy loads later would be the new version's.
        var start = new System.Diagnostics.ProcessStartInfo(Path.Combine(App, "Snake.exe"), args) { UseShellExecute = false, WorkingDirectory = App };
        System.Diagnostics.Process.GetCurrentProcess().Dispose();
        AppFiles? files = null;
        try
        {
            // A virus scanner may have taken one away: then the app would be half new.
            if (Directory.GetFiles(r.App, "*", SearchOption.AllDirectories).Length != r.Files) throw new InvalidOperationException(Tr.T("The update could not be opened."));
            r.Folder.Begin();
            files = AppFiles.Replace(App, r.App, r.Folder.Old);
            using (System.Diagnostics.Process.Start(start)) { }
        }
        catch (Exception e)
        {
            var words = Tr.F($"The update could not be installed: {Words(e)}");
            if (e is NotPutBackException || files?.Undo() == false) return words + "\n" + Tr.F($"Some files of this app could not be put back. They are in {r.Folder.Old}: copy them into {App} before you close Snake.");
            try { r.Folder.End(); }
            catch (Exception) { }
            return words;
        }
        // Not deleted: the old files only stay longer than needed.
        try { r.Folder.End(); }
        catch (Exception) { }
        return null;
    }

    /// The install did not happen. What was downloaded is not tried again.
    public void GiveUp(string problem)
    {
        Drop();
        Set(Doing.Nothing, problem);
    }

    /// Not now: what was downloaded waits for the button.
    public void Wait() => Set(Doing.Nothing, null);

    private static string Words(Exception e) => e is OperationCanceledException ? Tr.T("GitHub did not answer in time.") : Format.Sentence(e.Message);

    /// Without an account or a cookie. Redirects lead only to https (HttpClientHandler's own rule).
    private static HttpClient Client()
    {
        var c = new HttpClient(new HttpClientHandler { UseCookies = false }) { Timeout = TimeSpan.FromSeconds(30) };
        // GitHub refuses questions without one.
        c.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Snake", null));
        return c;
    }

    private static async Task<HttpResponseMessage> Ask(HttpClient client, string address)
    {
        var answer = await client.GetAsync(address, HttpCompletionOption.ResponseHeadersRead);
        if (answer.StatusCode == HttpStatusCode.OK) return answer;
        using (answer)
            throw new InvalidOperationException(answer.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests
                ? Tr.T("GitHub takes no more questions from this network for now. Try again in an hour.")
                : Tr.F($"GitHub answered {(int)answer.StatusCode}."));
    }

    /// One read, given up after 30 s without data.
    private static async Task<int> Read(Stream from, Memory<byte> part)
    {
        using var late = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        return await from.ReadAsync(part, late.Token);
    }

    private static async Task<byte[]> Small(HttpClient client, string address, int limit)
    {
        using var answer = await Ask(client, address);
        await using var from = await answer.Content.ReadAsStreamAsync();
        var all = new MemoryStream();
        var part = new byte[1 << 14];
        for (int n; (n = await Read(from, part)) > 0;)
        {
            if (all.Length + n > limit) throw new InvalidDataException(Tr.T("GitHub's answer could not be read."));
            all.Write(part, 0, n);
        }
        return all.ToArray();
    }
}
