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
    private readonly List<(string From, string To)> moved = [];

    private AppFiles() { }

    /// Moves every file of fresh into app, and the one it replaces into
    /// aside. All or nothing: when one cannot be moved, those before it go
    /// back, and the reason is thrown.
    public static AppFiles Replace(string app, string fresh, string aside)
    {
        var files = new AppFiles();
        try
        {
            foreach (var file in Directory.GetFiles(fresh, "*", SearchOption.AllDirectories))
            {
                var name = Path.GetRelativePath(fresh, file);
                var place = Path.Combine(app, name);
                if (File.Exists(place)) files.Move(place, Path.Combine(aside, name));
                files.Move(file, place);
            }
            return files;
        }
        catch
        {
            files.Undo();
            throw;
        }
    }

    private void Move(string from, string to)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(to)!);
        for (var tries = 1; ; tries++)
        {
            try { File.Move(from, to); break; }
            // A virus scanner may still be reading a file that is new here.
            catch (IOException) when (tries < 5 && !File.Exists(to) && !Directory.Exists(to)) { Thread.Sleep(200); }
        }
        moved.Add((from, to));
    }

    /// Everything back where it was.
    public void Undo()
    {
        for (var i = moved.Count - 1; i >= 0; i--) File.Move(moved[i].To, moved[i].From);
        moved.Clear();
    }
}
