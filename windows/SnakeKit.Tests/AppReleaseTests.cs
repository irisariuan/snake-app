using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using SnakeKit;
using Xunit;

public class AppReleaseTests
{
    [Fact]
    public void OnlyABuildNumber()
    {
        foreach (var bad in new[] { null, "", "1", "0.10.0", "20270101", "20270101.033", "20270101.03311", "20271301.0331", "20270101.2460", "20270101.033/", " 20270101.033", "２０２７０１０１.0331" })
            Assert.False(AppRelease.IsNumber(bad), bad);
        Assert.True(AppRelease.IsNumber("20270101.0331"));
        Assert.True(AppRelease.IsNewer("20270101.0000", "20261231.2359"));
        Assert.False(AppRelease.IsNewer("20270101.0331", "20270101.0331"));
        Assert.Equal("https://github.com/irisariuan/snake-app/releases/download/windows-20270101.0331/Snake-windows-x64.zip.sig", new AppRelease("20270101.0331", 5).Signature);
    }

    private static string Entry(string tag, string flags = "\"draft\":false,\"prerelease\":false", string file = "Snake-windows-x64.zip", string state = "uploaded", bool signed = true) =>
        $$"""{"tag_name":"{{tag}}",{{flags}},"assets":[{"name":"{{file}}","state":"{{state}}","size":7}{{(signed ? """,{"name":"Snake-windows-x64.zip.sig","state":"uploaded","size":71}""" : "")}}]}""";

    private static string? Newest(params string[] entries) => AppRelease.Newest($"[{string.Join(",", entries)}]")?.Number;

    [Fact]
    public void TheNewestOfTheWindowsReleases()
    {
        Assert.Null(Newest());
        Assert.Equal("20261226.0800", Newest(Entry("windows-20261225.1130"), Entry("windows-20261226.0800"), Entry("windows-20261226.0700")));
        Assert.Equal("20261225.1130", Newest(Entry("windows-20261225.1130"),
            Entry("windows-20261226.0800", "\"draft\":true,\"prerelease\":false"), Entry("windows-20261226.0800", "\"draft\":false,\"prerelease\":true"),
            Entry("windows-20261226.0800", file: "Other.zip"), Entry("windows-20261226.0800", state: "starter"), Entry("windows-20261226.0800", signed: false),
            Entry("mac-20261226.0800"), Entry("20261226.0800"), Entry("windows-9.9")));
        foreach (var bad in new[] { "{}", "[{}]", "no" }) Assert.Throws<InvalidDataException>(() => AppRelease.Newest(bad));
    }

    [Fact]
    public void TheAppHasItsKey()
    {
        using var key = ECDsa.Create();
        key.ImportFromPem(AppRelease.Key);
        Assert.Equal(256, key.KeySize);
    }

    /// Made with openssl as the workflow does it, with a key that is thrown away.
    [Fact]
    public void OpensslsSignature()
    {
        const string key = "-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEyW9E6S37NrdOUVz9ZJqgAjTCBc1y\nQaiaOhW5NnOi51A6ChRAWBaDGx6cxVUAeq4n9PayOIjBhwym65lcAmjvnA==\n-----END PUBLIC KEY-----";
        var signature = Convert.FromBase64String("MEQCIDEZqFrS0FlYW+Pr6uAPE4eKHNLnJ+aj3G5W0yA/HDQVAiAuaME9dbXoyZ2ZbZO+F7/U7pF9oCCwJ2jCqrz38Pr+gQ==");
        var hash = SHA256.HashData(Encoding.ASCII.GetBytes("the zip"));
        Assert.True(AppRelease.IsSigned(key, "20270101.0331", hash, signature));
        Assert.False(AppRelease.IsSigned(key, "20270102.0331", hash, signature));
        Assert.False(AppRelease.IsSigned(key, "20270101.0331", SHA256.HashData([1]), signature));
        Assert.False(AppRelease.IsSigned(key, "20270101.0331", hash, [.. signature[..^1], (byte)(signature[^1] ^ 1)]));
        Assert.False(AppRelease.IsSigned(key, "20270101.0331", hash, []));
        using var other = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        Assert.False(AppRelease.IsSigned(other.ExportSubjectPublicKeyInfoPem(), "20270101.0331", hash, signature));
    }

    private static string Folder(params (string Name, string Text)[] files)
    {
        var folder = Directory.CreateTempSubdirectory("snake-files-").FullName;
        foreach (var (name, text) in files)
        {
            var file = Path.Combine(folder, name);
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file, text);
        }
        return folder;
    }

    private static string Tree(string folder) => string.Join(" ", Directory.GetFiles(folder, "*", SearchOption.AllDirectories)
        .Select(f => Path.GetRelativePath(folder, f).Replace('\\', '/') + "=" + File.ReadAllText(f)).Order(StringComparer.Ordinal));

    [Fact]
    public void FilesAreReplacedAllOrNone()
    {
        var app = Folder(("Snake.exe", "1"), ("helper/snaked.exe", "1"), ("mine.txt", "mine"));
        var fresh = Folder(("Snake.exe", "2"), ("helper/snaked.exe", "2"), ("new/part.dll", "2"));
        var aside = Folder();
        var files = AppFiles.Replace(app, fresh, aside);
        Assert.Equal("Snake.exe=2 helper/snaked.exe=2 mine.txt=mine new/part.dll=2", Tree(app));
        Assert.Equal("Snake.exe=1 helper/snaked.exe=1", Tree(aside));
        Assert.True(files.Undo());
        Assert.Equal("Snake.exe=1 helper/snaked.exe=1 mine.txt=mine", Tree(app));
        Assert.Equal("Snake.exe=2 helper/snaked.exe=2 new/part.dll=2", Tree(fresh));
        // A folder stands where a file has to go.
        Directory.CreateDirectory(Path.Combine(app, "new", "part.dll"));
        Assert.ThrowsAny<Exception>(() => AppFiles.Replace(app, fresh, aside));
        Assert.Equal("Snake.exe=1 helper/snaked.exe=1 mine.txt=mine", Tree(app));
    }

    [Fact]
    public void AnUndoGoesPastWhatIsGone()
    {
        var app = Folder(("Snake.exe", "1"), ("a.dll", "1"), ("z.dll", "1"));
        var fresh = Folder(("Snake.exe", "2"), ("a.dll", "2"), ("z.dll", "2"));
        var aside = Folder();
        var files = AppFiles.Replace(app, fresh, aside);
        // A virus scanner takes the new one away: the old one still comes back.
        File.Delete(Path.Combine(app, "Snake.exe"));
        Assert.True(files.Undo());
        Assert.Equal("Snake.exe=1 a.dll=1 z.dll=1", Tree(app));
        fresh = Folder(("Snake.exe", "2"), ("a.dll", "2"), ("z.dll", "2"));
        files = AppFiles.Replace(app, fresh, aside);
        File.Delete(Path.Combine(aside, "a.dll"));
        Assert.False(files.Undo());
        Assert.Contains("Snake.exe=1", Tree(app));
        Assert.Contains("z.dll=1", Tree(app));
    }

    [Fact]
    public void OnlyWhatIsLeftOverIsTidied()
    {
        var work = Path.Combine(Folder(), "work");
        Assert.True(UpdateFolder.Tidy(work));
        var one = new UpdateFolder(work);
        File.WriteAllText(Path.Combine(one.New, "a"), "");
        // Linux deletes a file that is open.
        if (OperatingSystem.IsWindows())
        {
            Assert.False(UpdateFolder.Tidy(work));
            Assert.True(File.Exists(Path.Combine(one.New, "a")));
        }
        // Broken off while the files moved: the old ones stay.
        one.Begin();
        one.Dispose();
        Assert.True(UpdateFolder.Tidy(work));
        Assert.True(Directory.Exists(one.New));
        one.End();
        Assert.True(UpdateFolder.Tidy(work));
        Assert.False(Directory.Exists(work));
    }

    /// The real app, while it runs: windows-zip.yml builds it and names its
    /// folder. Windows lets the files of a running program be moved.
    [Fact]
    public async Task ARunningAppIsReplaced()
    {
        if (Environment.GetEnvironmentVariable("SNAKE_BUILT_APP") is not { Length: > 0 } built) return;
        var root = Directory.CreateTempSubdirectory("snake-update-").FullName;
        string app = Path.Combine(root, "app"), fresh = Path.Combine(app, "Snake-update.tmp", "new"), aside = Path.Combine(app, "Snake-update.tmp", "old");
        void Copy(string to)
        {
            foreach (var file in Directory.GetFiles(built, "*", SearchOption.AllDirectories))
            {
                var place = Path.Combine(to, Path.GetRelativePath(built, file));
                Directory.CreateDirectory(Path.GetDirectoryName(place)!);
                File.Copy(file, place);
            }
        }
        Copy(app);
        Copy(fresh);
        Process Start()
        {
            var info = new ProcessStartInfo(Path.Combine(app, "Snake.exe")) { UseShellExecute = false, WorkingDirectory = app };
            info.Environment["SNAKE_DEMO"] = "1";
            return Process.Start(info)!;
        }
        using var old = Start();
        await Task.Delay(15_000);
        Assert.False(old.HasExited, "the app did not stay open");
        AppFiles.Replace(app, fresh, aside);
        Assert.Empty(Directory.GetFiles(fresh, "*", SearchOption.AllDirectories));
        Assert.True(File.Exists(Path.Combine(aside, "Snake.exe")));
        await Task.Delay(3_000);
        Assert.False(old.HasExited, "the old app ended when its files moved");
        // The new one starts next to it, and the old files can go once the old one ended.
        using var now = Start();
        old.Kill();
        await old.WaitForExitAsync();
        await Task.Delay(15_000);
        Assert.False(now.HasExited, "the new app did not stay open");
        Directory.Delete(Path.Combine(app, "Snake-update.tmp"), true);
        now.Kill();
        await now.WaitForExitAsync();
    }
}
