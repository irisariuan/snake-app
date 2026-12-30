using System.Runtime.InteropServices;

namespace Snake;

/// Snake's icon in the notification area, made with Shell_NotifyIcon
/// (learn.microsoft.com/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw).
/// The Windows App SDK has no notification area API of its own, so this
/// keeps a hidden window of its own to hear the icon's clicks. The window
/// is a top-level one (never shown), because Explorer tells top-level
/// windows when the taskbar is made again ("TaskbarCreated",
/// learn.microsoft.com/windows/win32/shell/taskbar), and the icon must
/// then be added again.
///
/// Left click (NIN_SELECT) or Enter on the icon: Activated.
/// Right click or the menu key (WM_CONTEXTMENU): Menu is asked for the
/// items, the chosen item's action runs.
public sealed class TrayIcon : IDisposable
{
    /// One item of the icon's menu. Text null: a separator line.
    public sealed record Item(string? Text, Action? Run = null, bool Enabled = true, bool Checked = false, bool Default = false, List<Item>? Sub = null)
    {
        public static Item Line => new((string?)null);
    }

    public event Action? Activated;
    /// The pointer is over the icon, or its menu is about to open.
    public event Action? Near;
    public Func<List<Item>>? Menu { get; set; }

    private const uint CallbackMessage = 0x8000 + 1; // WM_APP + 1
    private const uint IconId = 1;
    // The window class is registered once per process, with one procedure
    // that hands each message to the icon owning that window. (Turning the
    // icon off and on makes a new TrayIcon; a class registered again would
    // fail and keep calling the old one.)
    private static readonly WndProc proc = Dispatch; // kept: windows call it for the process's life
    private static readonly Dictionary<IntPtr, TrayIcon> owners = [];
    private static bool registered;
    private readonly IntPtr window;
    private readonly uint taskbarCreated;
    private IntPtr icon;
    private string tip = "Snake";
    private bool added;

    public TrayIcon()
    {
        var instance = GetModuleHandleW(null);
        if (!registered)
        {
            var cls = new WNDCLASSEXW
            {
                cbSize = (uint)Marshal.SizeOf<WNDCLASSEXW>(),
                lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
                hInstance = instance,
                lpszClassName = "SnakeTrayWindow",
            };
            registered = RegisterClassExW(ref cls) != 0;
        }
        taskbarCreated = RegisterWindowMessageW("TaskbarCreated");
        window = CreateWindowExW(0, "SnakeTrayWindow", "Snake", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, instance, IntPtr.Zero);
        if (window != IntPtr.Zero) owners[window] = this;
    }

    /// Shows the icon file (an .ico) with its tooltip (at most 127 characters).
    public void Set(string iconFile, string tooltip)
    {
        var size = GetSystemMetrics(SM_CXSMICON);
        var next = LoadImageW(IntPtr.Zero, iconFile, IMAGE_ICON, size, size, LR_LOADFROMFILE);
        if (next != IntPtr.Zero)
        {
            if (icon != IntPtr.Zero) DestroyIcon(icon);
            icon = next;
        }
        tip = tooltip.Length > 127 ? tooltip[..127] : tooltip;
        Send(added ? NIM_MODIFY : NIM_ADD);
    }

    private void Send(uint what)
    {
        var data = Data();
        data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
        data.uCallbackMessage = CallbackMessage;
        data.hIcon = icon;
        data.szTip = tip;
        if (!Shell_NotifyIconW(what, ref data))
        {
            // Explorer may not be running yet; TaskbarCreated tells when it is.
            if (what == NIM_ADD) added = false;
            return;
        }
        if (what != NIM_ADD) return;
        added = true;
        // Version 4: right click and the menu key both send WM_CONTEXTMENU,
        // a left click or Enter sends NIN_SELECT.
        var v = Data();
        v.uVersionOrTimeout = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, ref v);
    }

    private NOTIFYICONDATAW Data() => new()
    {
        cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATAW>(),
        hWnd = window,
        uID = IconId,
        szTip = "",
        szInfo = "",
        szInfoTitle = "",
    };

    private static IntPtr Dispatch(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam) =>
        owners.TryGetValue(hwnd, out var owner) ? owner.OnMessage(hwnd, msg, wParam, lParam) : DefWindowProcW(hwnd, msg, wParam, lParam);

    private IntPtr OnMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == taskbarCreated && taskbarCreated != 0)
        {
            added = false;
            Send(NIM_ADD);
            return IntPtr.Zero;
        }
        if (msg == CallbackMessage)
        {
            // Version 4: LOWORD(lParam) = the event, wParam = where (x, y).
            var what = (uint)(lParam.ToInt64() & 0xFFFF);
            var x = (short)(wParam.ToInt64() & 0xFFFF);
            var y = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
            if (what is NIN_SELECT or NIN_KEYSELECT) Activated?.Invoke();
            else if (what == WM_MOUSEMOVE) Near?.Invoke();
            else if (what == WM_CONTEXTMENU)
            {
                Near?.Invoke();
                ShowMenu(x, y);
            }
            return IntPtr.Zero;
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    /// Opens the menu near the bottom right corner of the main screen, as
    /// if the icon there were right-clicked (used for screenshots).
    public void OpenMenuForPicture() => ShowMenu(GetSystemMetrics(0 /* SM_CXSCREEN */) - 40, GetSystemMetrics(1 /* SM_CYSCREEN */) - 60);

    private void ShowMenu(int x, int y)
    {
        var items = Menu?.Invoke();
        if (items is null || items.Count == 0) return;
        var actions = new List<Action>();
        var menu = Build(items, actions);
        // TrackPopupMenu's remarks: the window must be in front, or the menu
        // does not close on a click elsewhere; a message after it makes the
        // next menu stay open.
        SetForegroundWindow(window);
        var chosen = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, x, y, window, IntPtr.Zero);
        PostMessageW(window, 0 /* WM_NULL */, IntPtr.Zero, IntPtr.Zero);
        DestroyMenu(menu); // also destroys the submenus in it
        if (chosen > 0 && chosen <= actions.Count) actions[chosen - 1]();
    }

    private static IntPtr Build(List<Item> items, List<Action> actions)
    {
        var menu = CreatePopupMenu();
        foreach (var i in items)
        {
            if (i.Text is null)
            {
                AppendMenuW(menu, MF_SEPARATOR, UIntPtr.Zero, null);
                continue;
            }
            var flags = MF_STRING | (i.Enabled ? 0 : MF_GRAYED) | (i.Checked ? MF_CHECKED : 0);
            // An & in a name would underline the next letter.
            var text = i.Text.Replace("&", "&&");
            if (i.Sub is { Count: > 0 } sub)
            {
                var child = Build(sub, actions);
                AppendMenuW(menu, flags | MF_POPUP, (UIntPtr)(ulong)child.ToInt64(), text);
                continue;
            }
            uint id = 0;
            if (i.Run is { } run)
            {
                actions.Add(run);
                id = (uint)actions.Count;
            }
            AppendMenuW(menu, flags, (UIntPtr)id, text);
            if (i.Default && id > 0) SetMenuDefaultItem(menu, id, 0);
        }
        return menu;
    }

    public void Dispose()
    {
        if (added)
        {
            var data = Data();
            Shell_NotifyIconW(NIM_DELETE, ref data);
            added = false;
        }
        if (icon != IntPtr.Zero) DestroyIcon(icon);
        icon = IntPtr.Zero;
        if (window != IntPtr.Zero)
        {
            owners.Remove(window);
            DestroyWindow(window);
        }
    }

    // shellapi.h / winuser.h values.
    private const uint NIM_ADD = 0, NIM_MODIFY = 1, NIM_DELETE = 2, NIM_SETVERSION = 4;
    private const uint NIF_MESSAGE = 0x1, NIF_ICON = 0x2, NIF_TIP = 0x4, NIF_SHOWTIP = 0x80;
    private const uint NOTIFYICON_VERSION_4 = 4;
    private const uint NIN_SELECT = 0x400, NIN_KEYSELECT = 0x401; // WM_USER + 0, | NINF_KEY
    private const uint WM_CONTEXTMENU = 0x7B, WM_MOUSEMOVE = 0x200;
    private const uint MF_STRING = 0, MF_GRAYED = 0x1, MF_CHECKED = 0x8, MF_POPUP = 0x10, MF_SEPARATOR = 0x800;
    private const uint TPM_RIGHTBUTTON = 0x2, TPM_BOTTOMALIGN = 0x20, TPM_NONOTIFY = 0x80, TPM_RETURNCMD = 0x100;
    private const uint IMAGE_ICON = 1, LR_LOADFROMFILE = 0x10;
    private const int SM_CXSMICON = 49;

    private delegate IntPtr WndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct WNDCLASSEXW
    {
        public uint cbSize;
        public uint style;
        public IntPtr lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public IntPtr hInstance;
        public IntPtr hIcon;
        public IntPtr hCursor;
        public IntPtr hbrBackground;
        public string? lpszMenuName;
        public string lpszClassName;
        public IntPtr hIconSm;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATAW
    {
        public uint cbSize;
        public IntPtr hWnd;
        public uint uID;
        public uint uFlags;
        public uint uCallbackMessage;
        public IntPtr hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szTip;
        public uint dwState;
        public uint dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string szInfo;
        public uint uVersionOrTimeout;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string szInfoTitle;
        public uint dwInfoFlags;
        public Guid guidItem;
        public IntPtr hBalloonIcon;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool Shell_NotifyIconW(uint message, ref NOTIFYICONDATAW data);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandleW(string? name);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern ushort RegisterClassExW(ref WNDCLASSEXW cls);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowExW(uint exStyle, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);

    [DllImport("user32.dll")]
    private static extern IntPtr DefWindowProcW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyWindow(IntPtr hwnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterWindowMessageW(string name);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadImageW(IntPtr instance, string name, uint type, int cx, int cy, uint load);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr icon);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    [DllImport("user32.dll")]
    private static extern IntPtr CreatePopupMenu();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AppendMenuW(IntPtr menu, uint flags, UIntPtr id, string? text);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetMenuDefaultItem(IntPtr menu, uint item, uint byPosition);

    [DllImport("user32.dll")]
    private static extern int TrackPopupMenuEx(IntPtr menu, uint flags, int x, int y, IntPtr hwnd, IntPtr tpm);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyMenu(IntPtr menu);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetForegroundWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostMessageW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
}
