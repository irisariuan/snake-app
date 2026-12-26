using SnakeKit;

namespace Snake;

/// The computers this one manages, and the devices that manage this one.
/// Each computer has a model of its own on this computer's helper, which
/// makes the calls there; so its pages are the ones this computer has.
public sealed partial class AppModel
{
    /// The computer this model is about; null: this one.
    public Computer? Computer { get; private set; }

    /// That computer inside a sentence, and at its start.
    public string Here => Computer is { } c ? $"\u201c{c.Name}\u201d" : Tr.T("this computer");
    public string HereFirst => Computer is null ? Tr.T("This computer") : Here;

    /// What a server calls it, until the person writes something else.
    public string DeviceName => Computer?.Name ?? Environment.MachineName;

    /// The title of a refusal.
    public string NotSaved => Computer is null ? Tr.T("Could not save") : Tr.F($"Could not save on {Here}");

    /// The settings and the activity can be reached: on another computer
    /// only a newer Snake lets this one do so.
    public bool FullAccess => Computer is null || Status?.ConfigRevision is not null;

    /// The settings on screen were read from the helper.
    public bool ConfigRead => Computer is null ? Loaded : remoteRead;
    private bool remoteRead;

    /// The page about the model's computer that is open. The activity, and
    /// another computer's tunnels' keys, are read only for a page that
    /// shows them.
    public LivePage? Shown
    {
        get;
        set
        {
            field = value;
            if (value is not { NeedsActivity: true }) (Records, RecordsRead) = ([], false);
        }
    }

    /// Calls in a row that a network may lose before what is known of
    /// another computer goes off the screen.
    private int Patience => Computer is null ? 0 : 2;
    private int misses;

    private readonly Dictionary<string, AppModel> remotes = [];

    public List<Computer>? Computers { get; private set; }
    public string? ComputersProblem { get; private set; }
    public ControlView? Control { get; private set; }
    public string? ControlProblem { get; private set; }
    /// The policies of the computer this model is about.
    public List<PolicySwitch>? PolicySwitches { get; private set; }

    private EditLine<List<Computer>> ComputersLine => computersLine ??= new(list =>
    {
        Computers = list;
        foreach (var c in list ?? [])
            if (remotes.TryGetValue(c.Id, out var there)) there.Computer = c;
        // A removed computer's keys and activity are not kept.
        if (list is not null)
            foreach (var (id, there) in remotes.ToList())
                if (list.All(c => c.Id != id) && there is { Shown: null, Unanswered: 0, ProfileUnsaved: false }) remotes.Remove(id);
        Changed?.Invoke();
    }, () => Helper.ComputersAsync(), Why);
    private EditLine<List<Computer>>? computersLine;

    private EditLine<ControlView> ControlLine => controlLine ??= new(v =>
    {
        Control = v;
        Changed?.Invoke();
    }, () => Helper.ControlAsync(), Why);
    private EditLine<ControlView>? controlLine;

    private EditLine<List<PolicySwitch>> PolicyLine => policyLine ??= new(list =>
    {
        PolicySwitches = list;
        Changed?.Invoke();
    }, () => Helper.PoliciesAsync(), Why, Patience);
    private EditLine<List<PolicySwitch>>? policyLine;

    /// The model of a computer on the list.
    public AppModel Remote(Computer c)
    {
        if (!remotes.TryGetValue(c.Id, out var there)) remotes[c.Id] = there = new AppModel(this, c);
        return there;
    }

    /// Reads what the Devices page shows; it does so every two seconds.
    public async Task RefreshComputers()
    {
        var was = ComputersProblem;
        try
        {
            await ComputersLine.Refresh();
            ComputersProblem = null;
        }
        catch (Exception e) { ComputersProblem = Format.Sentence(e.Message); }
        if (was != ComputersProblem) Changed?.Invoke();
        if (Status is { Stopped: not true }) await RefreshControl();
    }

    public async Task RefreshControl()
    {
        var was = ControlProblem;
        try
        {
            await ControlLine.Refresh();
            ControlProblem = null;
        }
        catch (Exception e)
        {
            // Just started, and not there yet (see RefreshServer).
            ControlProblem = e.Message.Contains("routing is stopped") ? null : Format.Sentence(e.Message);
        }
        if (was != ControlProblem) Changed?.Invoke();
    }

    /// Reads another computer's state. It is on a network that may lose a
    /// call: its state stays on screen while a few in a row do not come back.
    private async Task RefreshRemote()
    {
        if (busy) return;
        if (Line.Waiting > 0)
        {
            // As in Refresh. Not before this computer lets its activity be read.
            if (FullAccess) await ReadActivity();
            return;
        }
        busy = true;
        var mark = Line.Mark;
        try
        {
            var status = await Helper.StatusAsync();
            if (!Line.Take(status, mark)) return;
            if (status.ConfigRevision is null)
            {
                try { await PolicyLine.Refresh(); }
                catch (Exception) { }
            }
            else if (Shown is { NeedsSettings: true })
            {
                if ((!remoteRead || rereadConfig || Outdated(status)) && await Saves.Reread()) (remoteRead, rereadConfig) = (true, false);
                if (Shown is { NeedsActivity: true })
                {
                    var records = await Helper.RecordsAsync();
                    if (Shown is { NeedsActivity: true }) (Records, RecordsRead) = (records, true);
                }
            }
            misses = 0;
            Problem = null;
            Loaded = true;
        }
        catch (Exception) when (!Line.IsFresh(mark))
        {
            // As in Refresh: something newer is on the screen.
            return;
        }
        catch (Exception e)
        {
            if (++misses <= Patience && Status is not null) return;
            Line.Failed(mark);
            Status = null;
            Problem = Said(e);
        }
        finally
        {
            busy = false;
        }
        Changed?.Invoke();
    }

    /// Just paired: on the list at once.
    public void AddedComputer(Computer made) => ComputersLine.Took([.. (Computers ?? []).Where(c => c.Id != made.Id), made]);

    // Changes, shown at once. Each returns why it was not made, null when it was.

    public Task<string?> ChangeComputer(Computer c, string name, string addr) => Told(ComputersLine.Add(
        list =>
        {
            if (list.Find(x => x.Id == c.Id) is { } x) (x.Name, x.Addr) = (name, addr);
        },
        () => Helper.ChangeComputerAsync(c.Id, name, addr)));

    public Task<string?> RemoveComputer(Computer c) => Told(ComputersLine.Add(
        list => list.RemoveAll(x => x.Id == c.Id), () => Helper.RemoveComputerAsync(c.Id)));

    public Task<string?> SetControl(bool on)
    {
        var port = Control?.Port ?? 0;
        return Told(ControlLine.Add(v => v.On = on, () => Helper.SetControlAsync(on, port)));
    }

    public Task<string?> RemoveController(Controller c) => Told(ControlLine.Add(
        v => v.Controllers.RemoveAll(x => x.Pin == c.Pin), () => Helper.RemoveControllerAsync(c.Name)));

    /// The computers whose tunnel is being made.
    public HashSet<string> Joining { get; } = [];

    /// Makes a tunnel to the Snake Server of a computer this one manages:
    /// it was paired once, so nothing is paired again. Returns why not.
    public async Task<string?> UseAsTunnel(Computer c)
    {
        if (!Joining.Add(c.Id)) return null;
        Changed?.Invoke();
        try { return await MakeTunnel(c, Remote(c)); }
        catch (Exception e) { return Said(e); }
        finally
        {
            Joining.Remove(c.Id);
            Changed?.Invoke();
        }
    }

    private async Task<string?> MakeTunnel(Computer c, AppModel there)
    {
        await there.RefreshServer();
        if (there.Server is not { } server) return there.ServerProblem ?? Tr.T("Its Snake Server did not answer");
        if (server.Status.Invite is not { Length: > 0 } invite) return Tr.T("Its Snake Server is off, or has no address for devices. Set that up on its Snake Server page first.");
        var made = await Helper.SnakeyImportAsync(invite, DeviceName);
        var device = there.ServerSetup.NewDevice(DeviceName, made);
        bool Listed(ServerConfig x) => x.Devices.Any(d => d.Pin == device.Pin);
        // It may be made again on a list that has it.
        if (await there.ChangeServer(x => { if (!Listed(x)) x.Devices.Add(device); }) is { } why)
        {
            // Its answer may be what got lost.
            await there.RefreshServer();
            if (there.ServerProblem is not null || !Listed(there.ServerSetup)) return why;
        }
        if (await Save(x => x.AddSnakey(c.Name, made.Conf)) is not { } refused) return null;
        try
        {
            if ((await Helper.ConfigAsync()).Tunnels.Any(t => t.SnakeyDevice()?.pin == made.Pin)) return null;
        }
        catch (Exception)
        {
            // Taken back only when it is known that the tunnel is not
            // there: one more device on the server does no harm.
            return refused;
        }
        _ = there.ChangeServer(x => x.Devices.RemoveAll(d => d.Pin == device.Pin));
        return refused;
    }

    /// Switches a policy of the computer this model is about.
    public Task<string?> SwitchPolicy(PolicySwitch p, bool on) => Told(PolicyLine.Add(
        list =>
        {
            if (list.Find(x => x.Id == p.Id) is { } x) x.On = on;
        },
        () => Helper.SetPolicyAsync(p.Id, on)));

    private async Task<string?> Told(Task<string?> change)
    {
        var why = await change;
        if (why is not null) refusals++;
        return why;
    }
}
