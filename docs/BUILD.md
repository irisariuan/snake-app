# Build the apps

Each app is a thin layer: pages, and a client for the
[helper's API](https://github.com/irisariuan/snake-core/blob/main/docs/API.md). The
routing is in [snake-core](https://github.com/irisariuan/snake-core), which you clone
beside this repository.

| Folder | What it is |
|---|---|
| `mac/` | The Mac app (Swift, SwiftUI) |
| `ios/` | The iPhone and iPad app. It uses `mac/Sources/SnakeKit` too. See [its README](../ios/README.md) |
| `android/` | The Android app (Kotlin, Jetpack Compose) |
| `windows/` | The Windows app (C#, WinUI 3) |
| `browser/` | The browser extension. See [its README](../browser/README.md) |
| `i18n/` | The translations of all apps. See [its README](../i18n/README.md) |

**To see the pages without any routing**, start an app with sample data. No helper and no
VPN is needed then.

## Mac

You need a Mac with macOS 26. With Xcode installed, the app also gets its actions for
Shortcuts and Siri.

```sh
cd mac
swift test                                          # the code behind the pages
sh scripts/bundle.sh                                # makes build/Snake.app
SNAKE_DEMO=1 build/Snake.app/Contents/MacOS/Snake   # sample data
```

To route, the app needs the helper inside. That needs Go, and
`brew install asio fmt lz4 openssl@3 autoconf automake libtool pkg-config`:

```sh
sh ../../snake-core/scripts/build-mac-helper.sh /tmp/snake/snaked
SNAKED=/tmp/snake/snaked sh scripts/bundle.sh
```

The `snake` command and the `openvpn` program that lie beside `snaked` go into the app
too. Such an app runs on the Mac that built it. It does not update itself, and says when
there is newer code.

`TEAM=<team id>` also signs it with your team in Xcode, which must be in the paid Apple
Developer Program. Only then does the app have the network extension, the widgets,
the Safari extension and the sync with iCloud. Move it to `/Applications` for that. The
network extension is switched on under **Diagnostics > Helper**.

| Folder | What it is |
|---|---|
| `Sources/SnakeKit` | Data, the API client, and views that the iPhone shares |
| `Sources/Snake` | The app |
| `Sources/SnakeFlows`, `Extension` | The network extension (experimental): macOS asks it about every TCP connection, and it asks the helper |
| `Sources/SnakeGlance`, `Widgets` | The widgets |

## Windows

You need the .NET 10 SDK, and Windows for the app itself.

```powershell
cd windows
dotnet test SnakeKit.Tests                    # the code behind the pages; on any system
.\scripts\build.ps1                           # makes build\Snake\Snake.exe
$env:SNAKE_DEMO = 1; build\Snake\Snake.exe    # sample data
```

With the helper inside. That needs Go, and MSYS2 in `C:\msys64`:

```powershell
powershell -File ..\..\snake-core\scripts\build-windows-helper.ps1 -Out C:\snake\snaked.exe
.\scripts\build.ps1 -Helper C:\snake\snaked.exe
```

| Option | What it does |
|---|---|
| `-Helper FILE` | Puts the helper in, with Wintun and OpenVPN's installer. Both are downloaded and checked |
| `-NoOpenVPN` | Leaves OpenVPN's installer out |
| `-Cli FILE` | Puts the `snake` command in `build\Snake\cli` |
| `-Arch arm64` | Builds for Arm |

`dotnet build Snake -r win-x64 -p:Platform=x64 -p:CheckOnly=true` checks the app's C# on
Linux or a Mac. The error from `MakePri.exe` at its end is expected there.

`SnakeKit` has the data and the API client, `Snake` the app.

## Android

You need a JDK and the Android SDK.

```sh
cd android
./gradlew testDemoDebugUnitTest     # the code behind the pages
./gradlew assembleDemoDebug         # sample data: never opens a VPN
```

The real app needs the core as a library. That also needs Go and the Android NDK.
Set `ANDROID_HOME` and `ANDROID_NDK_HOME` first:

```sh
mkdir -p app/libs
sh ../../snake-core/scripts/build-android.sh "$PWD/app/libs/snakecore.aar"
./gradlew assembleFullDebug
```

`sh scripts/pictures.sh <the demo APK> shots` takes a picture of every page on an emulator.

## What CI checks

A pull request runs only the tests of the apps whose files it changes. They cover the
code behind the pages: settings, rules, sync, talking to the core. The pages themselves
are not tested. The [release workflows](RELEASE.md) build the whole apps.

`python3 i18n/phrases.py --check` is not in CI. Run it before a pull request that adds or
changes a text. The browser extension's tests are quick and run every time. The `docs` workflow checks the links between
documents, and copies them to the wiki on `main`.
