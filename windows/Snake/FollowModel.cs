using SnakeKit;

namespace Snake;

/// Following a router (SnakeKit/Follow.cs). The helper changes its settings
/// by itself in these calls, so each takes its turn between the saves. All
/// return why the change was refused, null when it was made.
public sealed partial class AppModel
{
    /// What is followed; null: it cannot be asked.
    public async Task<FollowInfo?> ReadFollowing()
    {
        try { return await Helper.FollowingAsync(); }
        catch (Exception) { return null; }
    }

    public Task<string?> Follow(string router, string name) => Called(s => s.AskToFollow(router), null, () => Helper.FollowAsync(router, name));

    public Task<string?> StopFollowing(string router, bool remove) =>
        Called(s => s.NotFollowing(router), c => c.StopFollowing(router, remove), () => Helper.StopFollowingAsync(router, remove));

    public Task<string?> SetFollowTunnels(string router, Dictionary<string, string> tunnels) =>
        Called(null, null, () => Helper.FollowTunnelsAsync(router, tunnels));

    /// Changes a followed policy, which its router does. was: as it was read here.
    public Task<string?> EditFollowed(Policy was, Policy policy) => Called(null, c => c.PutFollowed(policy), () => Helper.EditFollowedAsync(was, policy));

    /// Makes a followed policy the person's own, instead of the router's or (keep) beside it.
    public Task<string?> MakeOwn(int id, bool keep) => Called(null, c => c.MakeOwn(id, keep), () => Helper.MakeOwnAsync(id, keep));

    /// Puts the list of sites for all connections into the policies. The list
    /// goes from the screen at once, and comes back when that is refused.
    public async Task<(MovedSites? moved, string? why)> MoveSites()
    {
        MovedSites? moved = null;
        var why = await Called(null, c => c.Intercept(m => (m.Domains, m.SiteRules) = ([], [])), async () =>
        {
            moved = await Helper.MoveSitesAsync(Tr.T("Intercepted sites"));
            return await Helper.StatusAsync();
        });
        return (moved, why);
    }

    public Task<string?> BringBack(string router, int id) => Called(null, null, () => Helper.BringBackAsync(router, id));

    /// guess and change make what is shown of it at once.
    private async Task<string?> Called(Action<HelperStatus>? guess, Action<ClientConfig>? change, Func<Task<HelperStatus>> send)
    {
        if (!ConfigRead) return Problem ?? Tr.T("The helper's settings are not loaded yet.");
        var mark = Line.Begin(guess is null ? null : Guess(guess));
        var ended = false;
        HelperStatus? answer = null;
        var call = Saves.Call(change is null ? null : shown =>
        {
            var next = shown.Copy();
            change(next);
            return next;
        }, async () => answer = await send());
        Changed?.Invoke();
        try
        {
            var outcome = await call;
            ended = true;
            if (answer is not null) Line.Took(mark, answer);
            else if (outcome.Saved) Line.Dropped(mark);
            else Line.Refused(mark);
            if (outcome.Saved)
            {
                if (outcome.Note is { } note) _ = Ui.Tell(MainWindow.Main.Content.XamlRoot, Tr.T("Saved, with a problem"), note);
                return null;
            }
            // The app may be waiting for it before it closes (see Settled).
            refusals++;
            return outcome.Undone ? outcome.Why
                : (outcome.Unsure ? Tr.T("This may not have been saved. ") : "") + outcome.Why + SaveQueue<ClientConfig>.AlsoUndone(outcome.Later);
        }
        finally
        {
            if (!ended) Line.Dropped(mark);
            Changed?.Invoke();
        }
    }
}
