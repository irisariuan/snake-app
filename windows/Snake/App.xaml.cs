using Microsoft.UI.Xaml;

namespace Snake;

public partial class App : Application
{
    private Window? window;

    public App()
    {
        InitializeComponent();
        SnakeKit.Countries.SystemName = code => new Windows.Globalization.GeographicRegion(code).DisplayName;
        // A crash leaves its reason in a file, so it can be reported.
        UnhandledException += (_, e) => Note("crash", e.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Note("crash", e.ExceptionObject);
        // SNAKE_TRACE=1 also writes down every error as it is raised.
        if (Environment.GetEnvironmentVariable("SNAKE_TRACE") == "1")
        {
            AppDomain.CurrentDomain.FirstChanceException += (_, e) => Note("trace", e.Exception + "\n" + Environment.StackTrace);
            DebugSettings.IsXamlResourceReferenceTracingEnabled = true;
            DebugSettings.XamlResourceReferenceFailed += (_, e) => Note("trace", "resource: " + e.Message);
            DebugSettings.BindingFailed += (_, e) => Note("trace", "binding: " + e.Message);
        }
    }

    internal static void Note(string kind, object what)
    {
        try { File.AppendAllText(Path.Combine(Path.GetTempPath(), $"snake-{kind}.txt"), what + "\n\n"); }
        catch (IOException) { }
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var model = AppModel.Make();
        if (!model.Demo) BrowserSettings.Renew();
        window = new MainWindow(model);
        window.Activate();
    }
}
