namespace SnakeKit;

/// What the notification area icon shows: a picture for the state, one
/// line that says it in words, and a line per tunnel. The same states
/// as the Mac's menu bar item (MenuSummary.swift).
public sealed class TraySummary
{
    public enum State
    {
        /// Policies apply, every tunnel in use is connected.
        Routing,
        /// At a saved router: the router carries the traffic.
        AtHome,
        /// A tunnel is up but has not heard from its server yet, or is restarting.
        Connecting,
        /// A tunnel is off or reports an error.
        Trouble,
        /// Paused: everything goes out directly for a while.
        Paused,
        /// Routing stopped.
        Off,
        /// The helper does not answer.
        NoHelper,
    }

    public State Now { get; }
    public string Title { get; }
    public List<string> Tunnels { get; } = [];

    /// Faint snake: nothing of this computer is routed now.
    public bool Dimmed => Now is State.Paused or State.Off or State.NoHelper;

    public TraySummary(HelperStatus? status, DateTimeOffset now)
    {
        if (status is null)
        {
            Now = State.NoHelper;
            Title = Tr.T("Helper not running");
            return;
        }
        if (status.Stopped == true)
        {
            Now = State.Off;
            Title = Tr.T("Routing stopped");
            return;
        }
        Tunnels.AddRange(status.Tunnels.Select(t => $"{t.Label}: {t.ShortState}"));
        if (status.Paused is { } p)
        {
            Now = State.Paused;
            Title = p.Text(now);
            return;
        }
        // Where a saved router carries the traffic, a resting tunnel of
        // this computer is no trouble.
        var atHome = status.RouterCarries;
        var waiting = !atHome && status.Tunnels.Any(t => t.IsRestarting || (t.Running && string.IsNullOrEmpty(t.Error) && t.LastHandshake is null && string.IsNullOrEmpty(t.Protocol)));
        Now = status.Trouble ? State.Trouble : atHome ? State.AtHome : waiting ? State.Connecting : State.Routing;
        Title = Now switch
        {
            State.Trouble => Tr.T("A tunnel is not working"),
            State.Connecting => Tr.T("Connecting"),
            State.AtHome or State.Routing when status.ExtensionPaused => Tr.T("An extension is paused"),
            State.AtHome => status.ModeText,
            _ => Tr.T("Routing"),
        };
    }

    /// The icon's tooltip: Windows shows at most 127 characters.
    public string Tip
    {
        get
        {
            var lines = new List<string> { Tr.T("Snake: ") + Title };
            lines.AddRange(Tunnels);
            var text = string.Join("\n", lines);
            return text.Length <= 127 ? text : text[..126] + "…";
        }
    }
}
