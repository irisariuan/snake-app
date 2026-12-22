using System.ComponentModel;
using System.Diagnostics;
using System.Security.Principal;
using Tr = SnakeKit.Tr;

namespace Snake;

/// Installing and removing the helper. The helper installs itself
/// (snaked.exe install); that needs an administrator, so the app starts
/// it with the "runas" verb and Windows shows its own consent prompt
/// (User Account Control).
public static class HelperInstall
{
    /// The helper the app carries: helper\snaked.exe next to the app,
    /// with wintun.dll beside it.
    public static string BundledHelper => Path.Combine(AppContext.BaseDirectory, "helper", "snaked.exe");

    public static bool HasBundledHelper => File.Exists(BundledHelper) && File.Exists(Path.Combine(AppContext.BaseDirectory, "helper", "wintun.dll"));

    /// The security identifier of the person using the app: the helper
    /// lets this account, and no other ordinary account, control it.
    public static string CurrentUserSid()
    {
        using var id = WindowsIdentity.GetCurrent();
        return id.User?.Value ?? "";
    }

    public static Task<string?> Install() => RunElevated("install", "-socket-owner", CurrentUserSid());

    public static Task<string?> Uninstall() => RunElevated("uninstall");

    /// Runs the bundled helper as administrator and waits for it.
    /// Returns null when it succeeded, otherwise what went wrong.
    private static async Task<string?> RunElevated(params string[] args)
    {
        if (!File.Exists(BundledHelper)) return Tr.T("This copy of the app does not carry the helper.");
        var info = new ProcessStartInfo(BundledHelper)
        {
            UseShellExecute = true,
            Verb = "runas",
            WindowStyle = ProcessWindowStyle.Hidden,
            WorkingDirectory = Path.GetDirectoryName(BundledHelper)!,
        };
        foreach (var a in args) info.ArgumentList.Add(a);
        try
        {
            using var p = Process.Start(info);
            if (p is null) return Tr.T("Windows did not start the helper's installer.");
            await p.WaitForExitAsync();
            return p.ExitCode == 0 ? null : Tr.F($"The helper's installer stopped with code {p.ExitCode}. Its log is in C:\\ProgramData\\Snake\\snake.log.");
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 1223)
        {
            // ERROR_CANCELLED: the person said no at the consent prompt.
            return Tr.T("Cancelled.");
        }
        catch (Win32Exception e)
        {
            return e.Message;
        }
    }
}
