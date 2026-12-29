using System.Text.Json.Serialization;

namespace SnakeKit;

// Managing one Snake computer from another device (snake-core
// daemon/control.go and daemon/computers.go), as on the Mac. Both
// computers are on one network and were paired by icons. The helper keeps
// the keys and makes the calls; the app names the computer by its id.

/// A computer this device may manage.
public sealed class Computer
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    /// Where it is: host:port.
    [JsonPropertyName("addr")] public string Addr { get; set; } = "";
    // What it said about itself the last time it was asked, only to show it
    // as one device. null: an older Snake, there or here.
    /// "darwin", "windows" or "linux".
    [JsonPropertyName("system")] public string? System { get; set; }
    [JsonPropertyName("router")] public bool Router { get; set; }
    /// The key it has as a router that is saved.
    [JsonPropertyName("router_key")] public string? RouterKey { get; set; }
    /// The pin of its Snake Server, which a tunnel to it names.
    [JsonPropertyName("server_pin")] public string? ServerPin { get; set; }
}

/// How pairing with a computer to manage ended: the computer, or why not.
public sealed class ComputerPaired
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("addr")] public string Addr { get; set; } = "";
    [JsonPropertyName("error")] public string? Error { get; set; }

    [JsonIgnore]
    public Computer? Made => Error is null && Id.Length > 0 ? new Computer { Id = Id, Name = Name, Addr = Addr } : null;
}

/// A policy's switch, as it counts now (the running profile's).
public sealed class PolicySwitch
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("on")] public bool On { get; set; }
    /// A folder it is in is off, so it does nothing.
    [JsonPropertyName("folder_off")] public bool FolderOff { get; set; }
    /// How its connections go now.
    [JsonPropertyName("text")] public string Text { get; set; } = "";

    /// Its second line. Just switched, the helper's words are about the
    /// other position.
    [JsonIgnore]
    public string Detail => FolderOff ? Tr.T("Its folder is off") : On == (Text != "Off") ? Tr.Said(Text) : On ? Tr.T("Turning on…") : Tr.T("Off");
}

/// A device that may manage this computer.
public sealed class Controller
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("pin")] public string Pin { get; set; } = "";
}

public sealed class ControlStatus : PartStatus;

/// Who may manage this computer, and how that goes.
public sealed class ControlView
{
    [JsonPropertyName("on")] public bool On { get; set; }
    [JsonPropertyName("port")] public int Port { get; set; }
    [JsonPropertyName("controllers")] public List<Controller> Controllers { get; set => field = value ?? []; } = [];
    [JsonPropertyName("status")] public ControlStatus Status { get; set => field = value ?? new(); } = new();
    /// Its file cannot be read; nothing can be changed until it is mended.
    [JsonPropertyName("file_error")] public string? FileError { get; set; }
}

/// The helper's calls about both sides.
public partial interface IHelperApi
{
    /// The computers this device may manage.
    Task<List<Computer>> ComputersAsync(CancellationToken ct = default);
    /// Computers on this network that wait for a device to pair.
    Task<List<PairServer>> ComputersNearbyAsync(CancellationToken ct = default);
    /// Connects to a waiting computer (address or "snake-control:" line)
    /// and says whether to enter its icons or to compare them.
    Task<PairJoin> ComputerPairAsync(string where, string deviceName, CancellationToken ct = default);
    Task<ComputerPaired> ComputerPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default);
    Task<List<Computer>> ChangeComputerAsync(string id, string name, string addr, CancellationToken ct = default);
    Task<List<Computer>> RemoveComputerAsync(string id, CancellationToken ct = default);
    /// The helper of a computer this device manages. It refuses what can
    /// be done only on the computer itself (stopping it, who manages it).
    IHelperApi Remote(string id);

    Task<List<PolicySwitch>> PoliciesAsync(CancellationToken ct = default);
    Task<List<PolicySwitch>> SetPolicyAsync(int id, bool on, CancellationToken ct = default);

    /// Who may manage this computer.
    Task<ControlView> ControlAsync(CancellationToken ct = default);
    Task<ControlView> SetControlAsync(bool on, int port, CancellationToken ct = default);
    Task<ControlView> RemoveControllerAsync(string name, CancellationToken ct = default);
    /// Waits for one device to pair, as ServerPairStartAsync does.
    Task<ServerPairing> ControlPairStartAsync(CancellationToken ct = default);
    Task<ServerPairing> ControlPairStatusAsync(CancellationToken ct = default);
    Task<ServerPairing> ControlPairAnswerAsync(string id, bool match, CancellationToken ct = default);
    Task ControlPairCancelAsync(string id, CancellationToken ct = default);
}

public sealed partial class HelperClient
{
    /// The computer whose helper is asked, through this one (null: this one).
    private readonly string? computer;

    private HelperClient(HttpClient http, string computer) => (this.http, this.computer) = (http, computer);

    /// Shares this client's connection; dispose of this one only.
    public IHelperApi Remote(string id) => new HelperClient(http, id);

    /// Where a call goes, and how long it may take: this helper gives a
    /// computer's helper its own time first.
    public static (string Path, int Seconds) Route(string path, int seconds, string? computer) =>
        computer is null ? (path, seconds) : ($"/v1/remote/{Uri.EscapeDataString(computer)}/{path["/v1/".Length..]}", seconds + 10);

    private async Task<T> Newer<T>(Task<T> call, string cannot)
    {
        try { return await call; }
        catch (HelperException e) when (!e.NotRunning && e.Message.Contains("404"))
        {
            throw new HelperException(Tr.F($"This helper is older and cannot {cannot}; update it on the Helper page."), older: true);
        }
    }

    public Task<List<Computer>> ComputersAsync(CancellationToken ct = default) =>
        Newer(Call<List<Computer>>(HttpMethod.Get, "/v1/computers", null, 15, ct), Tr.T("manage other computers"));

    public Task<List<PairServer>> ComputersNearbyAsync(CancellationToken ct = default) =>
        Call<List<PairServer>>(HttpMethod.Get, "/v1/computers/nearby", null, 15, ct);

    /// Finding and greeting the computer can take a few seconds.
    public Task<PairJoin> ComputerPairAsync(string where, string deviceName, CancellationToken ct = default) =>
        Call<PairJoin>(HttpMethod.Post, "/v1/computers/pair", PairAnswer.Join(where, deviceName), 30, ct);

    /// The person at an older computer may take a while to answer.
    public Task<ComputerPaired> ComputerPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) =>
        Call<ComputerPaired>(HttpMethod.Post, $"/v1/computers/pair/{Uri.EscapeDataString(id)}/answer", answer.Body, 600, ct);

    public async Task<List<Computer>> ChangeComputerAsync(string id, string name, string addr, CancellationToken ct = default)
    {
        await Send(HttpMethod.Put, "/v1/computers/" + Uri.EscapeDataString(id), Json.Write(new Dictionary<string, string> { ["name"] = name, ["addr"] = addr }), 15, ct);
        return await ComputersAsync(ct);
    }

    public Task<List<Computer>> RemoveComputerAsync(string id, CancellationToken ct = default) =>
        Call<List<Computer>>(HttpMethod.Delete, "/v1/computers/" + Uri.EscapeDataString(id), null, 15, ct);

    public Task<List<PolicySwitch>> PoliciesAsync(CancellationToken ct = default) =>
        Call<List<PolicySwitch>>(HttpMethod.Get, "/v1/policies", null, 15, ct);

    /// A policy's tunnel may have to start, as in a save.
    public Task<List<PolicySwitch>> SetPolicyAsync(int id, bool on, CancellationToken ct = default) =>
        Call<List<PolicySwitch>>(HttpMethod.Post, $"/v1/policies/{id}", Json.Write(new Dictionary<string, bool> { ["on"] = on }), 90, ct);

    public Task<ControlView> ControlAsync(CancellationToken ct = default) =>
        Newer(Call<ControlView>(HttpMethod.Get, "/v1/control", null, 15, ct), Tr.T("be managed from other devices"));

    public Task<ControlView> SetControlAsync(bool on, int port, CancellationToken ct = default) =>
        Call<ControlView>(HttpMethod.Put, "/v1/control", Json.Write(new { on, port }), 15, ct);

    public Task<ControlView> RemoveControllerAsync(string name, CancellationToken ct = default) =>
        Call<ControlView>(HttpMethod.Delete, "/v1/control/controllers/" + Uri.EscapeDataString(name), null, 15, ct);

    public Task<ServerPairing> ControlPairStartAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Post, "/v1/control/pair", PairAnswer.Wait, 15, ct);

    public Task<ServerPairing> ControlPairStatusAsync(CancellationToken ct = default) => Call<ServerPairing>(HttpMethod.Get, "/v1/control/pair", null, 15, ct);

    public Task<ServerPairing> ControlPairAnswerAsync(string id, bool match, CancellationToken ct = default) =>
        Call<ServerPairing>(HttpMethod.Post, $"/v1/control/pair/{Uri.EscapeDataString(id)}/answer", (match ? PairAnswer.Match : PairAnswer.Stop).Body, 15, ct);

    public Task ControlPairCancelAsync(string id, CancellationToken ct = default) =>
        Send(HttpMethod.Post, $"/v1/control/pair/{Uri.EscapeDataString(id)}/cancel", null, 15, ct);
}

public static partial class Snakey
{
    /// What the QR code of a computer that can be managed starts with.
    public const string ControlPrefix = "snake-control:";

    /// The address to give the helper from typed or pasted text, as
    /// PairTarget does for a server.
    public static string? ControlTarget(string? text) => Target(text, ControlPrefix);
}

/// The sample computers of the stand-in helper.
public sealed partial class DemoHelper
{
    /// The pin of Studio's Snake Server; the tunnel made from its invite has it.
    private const string ServerPin = "sha256:Hx2mKc0pV7rT9sW1yZ3bN5dF8gJ4lQ6eA0uI2oP7vXk";
    private readonly List<Computer> computers =
    [
        new() { Id = "studio", Name = Tr.T("Studio"), Addr = "192.168.50.20:7446", System = "darwin", ServerPin = ServerPin },
        new() { Id = "nas", Name = "Home Server", Addr = "homeserver.local:7446", System = "linux" },
    ];
    private readonly ControlView control = new()
    {
        On = true, Port = 7446, Status = new ControlStatus { On = true, Running = true },
        Controllers = [new() { Name = Tr.T("Phone"), Pin = "sha256:sample-phone" }],
    };

    private static Task<T> Copy<T>(T value) where T : class => Task.FromResult(Json.Read<T>(Json.Write(value)));

    public Task<List<Computer>> ComputersAsync(CancellationToken ct = default) => Copy(computers);

    public Task<List<PairServer>> ComputersNearbyAsync(CancellationToken ct = default) =>
        Task.FromResult<List<PairServer>>([new() { Name = "Living Room PC", Addr = "192.168.50.33:7445" }]);

    public Task<PairJoin> ComputerPairAsync(string where, string deviceName, CancellationToken ct = default) => PairJoinAsync(where, deviceName, ct);

    public async Task<ComputerPaired> ComputerPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default)
    {
        await Task.Delay(300, ct);
        if (answer == PairAnswer.Stop) return new() { Error = Tr.T("the icons differed, so nothing was paired") };
        var made = new Computer { Id = Guid.NewGuid().ToString(), Name = "Living Room PC", Addr = "192.168.50.33:7446" };
        computers.Add(made);
        return new() { Id = made.Id, Name = made.Name, Addr = made.Addr };
    }

    public Task<List<Computer>> ChangeComputerAsync(string id, string name, string addr, CancellationToken ct = default)
    {
        var c = computers.Find(c => c.Id == id) ?? throw new HelperException(Tr.T("no such computer"));
        (c.Name, c.Addr) = (name, addr);
        return Copy(computers);
    }

    public Task<List<Computer>> RemoveComputerAsync(string id, CancellationToken ct = default)
    {
        computers.RemoveAll(c => c.Id == id);
        return Copy(computers);
    }

    /// Another stand-in, so what is changed there does not show here.
    public IHelperApi Remote(string id) => new DemoHelper();

    public async Task<List<PolicySwitch>> PoliciesAsync(CancellationToken ct = default)
    {
        var s = await StatusAsync(ct);
        var profile = cfg.ShownProfile(s);
        return cfg.Policies.Select(p => new PolicySwitch
        {
            Id = p.Id, Name = p.Name, On = cfg.SwitchOn(p.Id, profile), FolderOff = !cfg.FolderOn(p),
            Text = s.Policies?.Find(w => w.Id == p.Id)?.Text ?? "",
        }).ToList();
    }

    public async Task<List<PolicySwitch>> SetPolicyAsync(int id, bool on, CancellationToken ct = default)
    {
        cfg.SetSwitch(id, on, cfg.ShownProfile(await StatusAsync(ct)));
        revision++;
        return await PoliciesAsync(ct);
    }

    public Task<ControlView> ControlAsync(CancellationToken ct = default) => Copy(control);

    public Task<ControlView> SetControlAsync(bool on, int port, CancellationToken ct = default)
    {
        (control.On, control.Port) = (on, port);
        control.Status.On = control.Status.Running = on;
        return Copy(control);
    }

    public Task<ControlView> RemoveControllerAsync(string name, CancellationToken ct = default)
    {
        control.Controllers.RemoveAll(c => c.Name == name);
        return Copy(control);
    }

    public async Task<ServerPairing> ControlPairStartAsync(CancellationToken ct = default)
    {
        await ServerPairStartAsync(ct);
        pairing!.Qr = Snakey.ControlPrefix + "192.168.50.12:7445";
        return await Now(pairing);
    }

    public async Task<ServerPairing> ControlPairStatusAsync(CancellationToken ct = default)
    {
        var devices = server.Devices.Count;
        var p = await ServerPairStatusAsync(ct);
        if (server.Devices.Count > devices)
        {
            server.Devices.RemoveAt(devices);
            control.Controllers.Add(new() { Name = Tr.T("Tablet"), Pin = "sha256:sample-" + p.Id });
        }
        return p;
    }

    public Task<ServerPairing> ControlPairAnswerAsync(string id, bool match, CancellationToken ct = default) => ServerPairAnswerAsync(id, match, ct);

    public Task ControlPairCancelAsync(string id, CancellationToken ct = default) => ServerPairCancelAsync(id, ct);
}
