namespace Snake;

/// The files and downloads that the rule list page is reading, and how the
/// last refresh of each list went. Kept with the model, so that they show
/// again when the page is opened again. UI thread only.
public sealed class RuleListWork
{
    /// What is being read into new lists.
    public List<string> Reading { get; } = [];
    /// The lists being refreshed.
    public HashSet<string> Refreshing { get; } = [];
    public Dictionary<string, string> Said { get; } = [];
}
