using System.Globalization;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace SnakeKit;

/// A version of the Windows app on the project's releases page, made by
/// .github/workflows/windows-zip.yml. Number: when it was built, in UTC
/// ("20270101.0331"); behind "windows-" it is the release's tag.
/// Size: of the zip, in bytes.
public sealed record AppRelease(string Number, long Size)
{
    private const string Repository = "irisariuan/snake-app";
    private const string Tag = "windows-";
    public const string File = "Snake-windows-x64.zip";
    public const string SignatureFile = File + ".sig";
    public const string List = $"https://api.github.com/repos/{Repository}/releases?per_page=100";

    public string Download => $"https://github.com/{Repository}/releases/download/{Tag}{Number}/{File}";
    public string Signature => Download + ".sig";

    /// Only such a number: it becomes part of an address.
    public static bool IsNumber(string? text) =>
        text is { Length: 13 } && text.All(c => char.IsAsciiDigit(c) || c == '.')
        && DateTime.TryParseExact(text, "yyyyMMdd.HHmm", CultureInfo.InvariantCulture, DateTimeStyles.None, out _);

    /// Both are numbers: as long as each other, so the letters' order is the time's.
    public static bool IsNewer(string number, string than) => string.CompareOrdinal(number, than) > 0;

    /// The newest one in GitHub's answer; null when there is none. One
    /// without a signature does not count: it cannot be installed.
    public static AppRelease? Newest(string answer)
    {
        try
        {
            using var all = JsonDocument.Parse(answer);
            AppRelease? newest = null;
            foreach (var r in all.RootElement.EnumerateArray())
            {
                if (r.GetProperty("draft").GetBoolean() || r.GetProperty("prerelease").GetBoolean()) continue;
                var tag = r.GetProperty("tag_name").GetString() ?? "";
                if (!tag.StartsWith(Tag, StringComparison.Ordinal) || !IsNumber(tag[Tag.Length..])) continue;
                long Uploaded(string name) => r.GetProperty("assets").EnumerateArray()
                    .Where(a => a.GetProperty("name").GetString() == name && a.GetProperty("state").GetString() == "uploaded")
                    .Select(a => a.GetProperty("size").GetInt64()).FirstOrDefault();
                var size = Uploaded(File);
                if (size <= 0 || Uploaded(SignatureFile) <= 0) continue;
                if (newest is null || IsNewer(tag[Tag.Length..], newest.Number)) newest = new(tag[Tag.Length..], size);
            }
            return newest;
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            throw new InvalidDataException(Tr.T("GitHub's answer could not be read."));
        }
    }

    /// The public half of the key that signs the releases, in PEM:
    /// update-key.pem, built into this library. null: there is none yet, and
    /// then the app does not update itself.
    public static string? Key
    {
        get
        {
            using var file = Assembly.GetExecutingAssembly().GetManifestResourceStream("update-key.pem");
            return file is null ? null : new StreamReader(file).ReadToEnd();
        }
    }

    /// What is signed: the file's name and version with its SHA-256, so that
    /// an older release cannot pass for a newer one. windows-zip.yml writes
    /// the same.
    public static byte[] Signed(string number, byte[] sha256) =>
        Encoding.ASCII.GetBytes($"snake update\n{File}\n{number}\n{Convert.ToHexStringLower(sha256)}\n");

    /// Whether the signature (ECDSA on P-256 with SHA-256, as openssl writes
    /// it) is the key's, for this version and a file with this SHA-256.
    public static bool IsSigned(string key, string number, byte[] sha256, byte[] signature)
    {
        try
        {
            using var k = ECDsa.Create();
            k.ImportFromPem(key);
            return k.VerifyData(Signed(number, sha256), signature, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence);
        }
        catch (CryptographicException)
        {
            return false;
        }
    }
}
