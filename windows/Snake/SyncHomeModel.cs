using SnakeKit;

namespace Snake;

/// This computer as the home device of others (SnakeKit/SyncHome.cs).
public sealed partial class AppModel
{
    /// Null: not known (yet), or routing is stopped.
    public SyncHomeView? SyncHome { get; private set; }
    public string? SyncHomeProblem { get; private set; }

    private EditLine<SyncHomeView> SyncHomeLine => syncHomeLine ??= new(v =>
    {
        SyncHome = v;
        Changed?.Invoke();
    }, () => Helper.SyncHomeAsync(), e => Why(e, Said(e).ControlsShown()));
    private EditLine<SyncHomeView>? syncHomeLine;

    /// The Sync page reads it every two seconds while it is open.
    public async Task RefreshSyncHome()
    {
        if (Status is not { Stopped: not true }) return;
        var was = SyncHomeProblem;
        try
        {
            await SyncHomeLine.Refresh();
            SyncHomeProblem = null;
        }
        catch (Exception e)
        {
            // Just started, and not there yet (see RefreshServer).
            SyncHomeProblem = e.Message.Contains("routing is stopped") ? null : Said(e).ControlsShown();
        }
        if (was != SyncHomeProblem) Changed?.Invoke();
    }

    public Task<string?> SwitchSyncHome(bool on)
    {
        var port = SyncHome?.Port ?? 0;
        return Told(SyncHomeLine.Add(v => v.On = on, () => Helper.SetSyncHomeAsync(on, port)));
    }

    public Task<string?> RemoveSyncDevice(Controller d) => Told(SyncHomeLine.Add(
        v => v.Devices.RemoveAll(x => x.Pin == d.Pin), () => Helper.RemoveSyncDeviceAsync(d.Name)));

    public Task<string?> RestoreSync(SyncCopy copy) => Told(SyncHomeLine.Add(
        v => (v.Doc, v.Damaged, v.Trouble) = (copy, false, ""), () => Helper.RestoreSyncAsync(copy.Tag)));

    public Task<string?> ClearSyncHome() => Told(SyncHomeLine.Add(
        v => (v.Doc, v.Copies, v.Damaged, v.Trouble) = (new(), [], false, ""), () => Helper.ClearSyncHomeAsync()));

    /// This computer lets itself in. Again, after it was taken off the list.
    public async Task<string?> SyncHere()
    {
        var name = DeviceName;
        var problem = await Told(SyncLine.Add(v => (v.Home, v.Here, v.On, v.Busy, v.Problem, v.Needs) = (name, true, true, true, "", ""), () => Helper.SyncHereAsync(name),
            made: v => v is { Here: true, Needs: not SyncView.NeedsPairing }));
        await RefreshSyncHome();
        return problem;
    }

    /// Waits for a device that is to sync through this computer.
    public Task<ServerPairing> StartSyncHomePairing() => StartPairing(() => Helper.SyncHomePairAsync(), id => Helper.SyncHomePairCancelAsync(id));
}
