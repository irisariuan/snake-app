namespace SnakeKit;

/// Puts the files of a new version in the place of those of a running app.
///
/// Windows does not let a running program be overwritten or deleted, but its
/// files can be renamed: the old ones move aside, into a folder on the same
/// drive, and the program runs on with them until it ends. Only files that
/// the new version has are touched: what else is in the folder (it may be
/// any folder the person unpacked the app into) stays.
public sealed class AppFiles
{
    private readonly List<(string From, string To, bool Old)> moved = [];

    private AppFiles() { }

    /// Moves every file of fresh into app, and the one it replaces into
    /// aside. All or nothing: when one cannot be moved, those before it go
    /// back, and the reason is thrown; a NotPutBackException when not all
    /// old files could go back.
    public static AppFiles Replace(string app, string fresh, string aside)
    {
        var files = new AppFiles();
        try
        {
            foreach (var file in Directory.GetFiles(fresh, "*", SearchOption.AllDirectories))
            {
                var name = Path.GetRelativePath(fresh, file);
                var place = Path.Combine(app, name);
                if (File.Exists(place)) files.Move(place, Path.Combine(aside, name), true);
                files.Move(file, place, false);
            }
            return files;
        }
        catch (Exception e)
        {
            if (!files.Undo()) throw new NotPutBackException(e);
            throw;
        }
    }

    private void Move(string from, string to, bool old)
    {
        MoveFile(from, to);
        moved.Add((from, to, old));
    }

    private static void MoveFile(string from, string to)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(to)!);
        for (var tries = 1; ; tries++)
        {
            try { File.Move(from, to); return; }
            // A virus scanner may still be reading a file that is new here.
            catch (IOException) when (tries < 5 && File.Exists(from) && !File.Exists(to) && !Directory.Exists(to)) { Thread.Sleep(200); }
        }
    }

    /// Everything back where it was, as far as it goes: one file that
    /// cannot be moved does not keep the others. False when an old file is
    /// not back; it is still in aside.
    public bool Undo()
    {
        var all = true;
        for (var i = moved.Count - 1; i >= 0; i--)
        {
            var (from, to, old) = moved[i];
            // A new file may be gone: a virus scanner took it away. Only the old ones matter.
            try { MoveFile(to, from); }
            catch (Exception) { if (old) all = false; }
        }
        moved.Clear();
        return all;
    }
}

/// Some old files are not back in the app's folder. InnerException: what went wrong first.
public sealed class NotPutBackException(Exception why) : IOException(why.Message, why);

/// The folder of one update, next to the app's files: what was downloaded
/// (New) and the app's old files (Old). Each try has its own, and holds it
/// until it is given up or the app ends, so a second copy of the app, or an
/// earlier try that is being cleaned up, does not take files away from it.
public sealed class UpdateFolder : IDisposable
{
    private const string Lock = ".lock";
    private readonly string folder;
    private readonly FileStream held;

    public string New => Path.Combine(folder, "new");
    public string Old => Path.Combine(folder, "old");
    public string Zip => Path.Combine(folder, "app.zip");

    /// The app's files are on their way. When this is still there later, the
    /// app ended midway or they did not all come back: then the old files
    /// stay, as no other copy of them exists.
    private string Moving => Path.Combine(folder, "moving");

    public UpdateFolder(string work)
    {
        Directory.CreateDirectory(work);
        folder = Path.Combine(work, Guid.NewGuid().ToString("N")[..8]);
        // First: a folder without it counts as left over. Windows removes it also when the app is ended from outside.
        held = new FileStream(folder + Lock, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose);
        try { Directory.CreateDirectory(New); }
        catch { held.Dispose(); throw; }
    }

    public void Begin() => File.WriteAllText(Moving, "");

    /// The app's folder is whole again, with the new files or the old ones.
    public void End() => File.Delete(Moving);

    public void Dispose() => held.Dispose();

    /// Deletes what earlier updates left in work. True when nothing is left to do.
    public static bool Tidy(string work)
    {
        if (!Directory.Exists(work)) return true;
        var done = true;
        foreach (var folder in Directory.GetDirectories(work))
        {
            if (File.Exists(Path.Combine(folder, "moving"))) continue;
            try
            {
                // Windows refuses this while the update that made it goes on.
                File.Delete(folder + Lock);
                Directory.Delete(folder, true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { done = false; }
        }
        // Only when empty.
        try { if (done) Directory.Delete(work); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return done;
    }
}
