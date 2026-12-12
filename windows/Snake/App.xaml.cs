using Microsoft.UI.Xaml;

namespace Snake;

public partial class App : Application
{
    private Window? window;

    public App()
    {
        InitializeComponent();
        // A crash leaves its reason in a file, so it can be reported.
        UnhandledException += (_, e) =>
        {
            try { File.WriteAllText(Path.Combine(Path.GetTempPath(), "snake-crash.txt"), e.Exception.ToString()); }
            catch (IOException) { }
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        window = new MainWindow(AppModel.Make());
        window.Activate();
    }
}
