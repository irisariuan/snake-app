using SnakeKit;

namespace Snake;

/// The files and downloads that the rule list page is reading, and how the
/// last refresh of each list went. Kept with the model, so that they show
/// again when the page is opened again. UI thread only.
public sealed class RuleListWork
{
    /// What is being read into new lists.
    public List<string> Reading { get; } = [];
    /// New lists that were read, or why one was not. They wait until their
    /// computer's page is on screen: nothing else says whose they are.
    public Queue<Read> Done { get; } = [];
    /// Something came into Done.
    public event Action? Finished;

    /// Problem: a title and a text, when there is no list. Mitm: a MITM rule
    /// list was read, not a List.
    public sealed record Read(RuleList List, string? Note, (string Title, string Text)? Problem = null, MitmList? Mitm = null);

    public void Finish(Read read)
    {
        Done.Enqueue(read);
        Finished?.Invoke();
    }

    /// The lists being refreshed.
    public HashSet<string> Refreshing { get; } = [];
    public Dictionary<string, string> Said { get; } = [];
}
