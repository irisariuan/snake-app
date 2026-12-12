# snake-app

The apps for [snake](https://github.com/irisariuan/snake) on your own
devices. Each app is a thin layer over one shared routing core (the
`snaked` helper, kept in its own repository); this repository holds the
per-platform apps.

| Platform | Folder | State |
| --- | --- | --- |
| Mac (macOS 26 or later) | `mac/` | first version: policies, tunnels, router (connected mode), activity, helper install |
| iPhone | | waits for a paid Apple developer account (Network Extension) |
| Windows (10 version 2004 or later, 11) | `windows/` | first version: the same pages as the Mac app, helper service install |
| Android, Linux | | not started |

## Mac

A Swift package, no Xcode project needed.

    cd mac
    swift test                      # the data layer
    sh scripts/bundle.sh            # builds build/Snake.app
    SNAKE_DEMO=1 build/Snake.app/Contents/MacOS/Snake   # sample data, no helper

- `Sources/SnakeKit`: data types and the client for the helper's local
  API (HTTP on the unix socket `/var/run/snake.sock`). No UI.
- `Sources/Snake`: the SwiftUI app. It uses the standard split view,
  toolbars, grouped forms and sheets, which is how Apple says to adopt
  Liquid Glass: the system draws the glass for navigation and controls,
  and the content stays plain.

`SNAKED=/path/to/snaked sh scripts/bundle.sh` puts the helper inside the
app; the Helper page then installs it (macOS asks for an administrator
password).

### Connected mode

The Router page switches between working alone and working with a snake
router. With a router, on the home network the router carries the
traffic and the Mac only tells it which of the router's offered policies
a connection follows; away from home the Mac uses its own tunnels. The
router never gives its tunnel keys to the Mac. Pairing is one click: the
page shows the key fingerprint of the snake router it found, and
"Use This Router as Home" saves that key.

## Windows

A WinUI 3 app (Windows App SDK, C#, .NET 10). It is not packaged: the
build is a folder that carries .NET and the Windows App SDK, so it runs
on a Windows that has neither.

    cd windows
    dotnet test SnakeKit.Tests                  # the data layer (runs on any system)
    .\scripts\build.ps1                         # builds build\Snake\Snake.exe
    $env:SNAKE_DEMO = 1; build\Snake\Snake.exe   # sample data, no helper

- `SnakeKit`: data types and the client for the helper's local API
  (HTTP on the named pipe `\\.\pipe\snake`). No UI.
- `Snake`: the app. Its pages are written in C#, with the standard
  WinUI controls (NavigationView, TitleBar, Mica, InfoBar, ContentDialog)
  and the system's theme colors, so it follows light and dark mode.

`.\scripts\build.ps1 -Helper C:\path\snaked.exe` puts the helper and
`wintun.dll` (downloaded from wintun.net, signature checked) in
`build\Snake\helper`; the Helper page then installs it as a Windows
service after one administrator prompt. `-Arch arm64` builds for Arm.

`dotnet build Snake -r win-x64 -p:Platform=x64 -p:CheckOnly=true` type
checks the app's C# on Linux or a Mac (the XAML compiler only runs on
Windows; the error from `MakePri.exe` at the end is expected there).
