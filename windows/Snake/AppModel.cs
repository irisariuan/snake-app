using Microsoft.UI.Dispatching;
using SnakeKit;

namespace Snake;

/// What the app knows, kept fresh from the helper. Pages listen to
/// Changed and redraw.
public sealed class AppModel
{
    public IHelperApi Helper { get; }
    public bool Demo { get; }

    public HelperStatus? Status { get; private set; }
    public ClientConfig Config { get; private set; } = new();
    public List<FlowRecord> Records { get; private set; } = [];
    /// Why the helper cannot be asked; null when it answers.
    public string? Problem { get; private set; }
    /// True when nothing answers at all (not installed, or stopped).
    public bool HelperMissing { get; private set; }
    public bool Loaded { get; private set; }

    /// SHA-256 of the helper this app carries, null when it carries none.
    public string? BundledBuild { get; }
    public bool UpdateNeeded => HelperUpdate.Needed(Status, BundledBuild);

    public event Action? Changed;

    private DispatcherQueueTimer? timer;
    private bool busy;

    public AppModel(IHelperApi helper, bool demo)
    {
        Helper = helper;
        Demo = demo;
        BundledBuild = demo ? null : HelperUpdate.BuildOf(HelperInstall.BundledHelper);
    }

    /// The model the environment asks for: SNAKE_DEMO=1 gives sample
    /// data without a helper, SNAKE_PIPE another pipe name.
    public static AppModel Make()
    {
        if (Environment.GetEnvironmentVariable("SNAKE_DEMO") == "1") return new AppModel(new DemoHelper(), true);
        var pipe = Environment.GetEnvironmentVariable("SNAKE_PIPE");
        return new AppModel(new HelperClient(string.IsNullOrEmpty(pipe) ? HelperClient.DefaultPipe : pipe), false);
    }

    /// Starts asking the helper every two seconds. Call on the UI thread.
    public void Start()
    {
        timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(2);
        timer.Tick += async (_, _) => await Refresh();
        timer.Start();
        _ = Refresh(withConfig: true);
    }

    public async Task Refresh(bool withConfig = false)
    {
        if (busy) return;
        busy = true;
        try
        {
            Status = await Helper.StatusAsync();
            if (withConfig || !Loaded) Config = await Helper.ConfigAsync();
            // A stopped helper keeps its settings readable but has no connections to show.
            Records = Status.Stopped == true ? [] : await Helper.RecordsAsync();
            Problem = null;
            HelperMissing = false;
            Loaded = true;
        }
        catch (HelperException e)
        {
            Status = null;
            Problem = e.Message;
            HelperMissing = e.NotRunning;
            Loaded = false;
        }
        catch (Exception e)
        {
            Status = null;
            Problem = e.Message;
            Loaded = false;
        }
        finally
        {
            busy = false;
        }
        Changed?.Invoke();
    }

    /// Changes the configuration and saves it. Returns what the helper
    /// said when it refused, null when it was saved.
    public async Task<string?> Save(Action<ClientConfig> change)
    {
        // Without the helper's settings in hand, a save would replace them with an empty set.
        if (!Loaded) return Problem ?? "The helper's settings are not loaded yet.";
        var next = Config.Copy();
        change(next);
        try
        {
            Status = await Helper.SetConfigAsync(next);
            Config = await Helper.ConfigAsync();
            Changed?.Invoke();
            return null;
        }
        catch (Exception e)
        {
            // An older helper refuses settings it does not know yet.
            var why = Format.Sentence(e.Message);
            return UpdateNeeded && e is HelperException { NotRunning: false }
                ? why + "\n\nThe helper on this computer is not the one that came with this app. Update it on the Helper page, then save again."
                : why;
        }
    }

    /// Starts or stops routing; the helper keeps running either way.
    /// Returns what the helper said when it could not, null when done.
    public async Task<string?> SetRouting(bool on)
    {
        try
        {
            Status = on ? await Helper.StartAsync() : await Helper.StopAsync();
            Changed?.Invoke();
            return null;
        }
        catch (Exception e)
        {
            return e.Message;
        }
    }

    /// Pauses for some minutes (0: until resumed), or resumes (null).
    public async Task<string?> SetPause(int? minutes)
    {
        try
        {
            Status = minutes is { } m ? await Helper.PauseAsync(m) : await Helper.ResumeAsync();
            Changed?.Invoke();
            return null;
        }
        catch (Exception e)
        {
            return e.Message;
        }
    }

    public async Task CheckHome()
    {
        try
        {
            Status = await Helper.CheckHomeAsync();
            Changed?.Invoke();
        }
        catch (HelperException) { }
    }
}
