# snake-app

The apps for [snake](https://github.com/irisariuan/snake) on your own
devices. Each app is a thin layer over one shared routing core (the
`snaked` helper, kept in its own repository); this repository holds the
per-platform apps.

The Snake App has two modes, which can be on together: as a **Snake
Client** it routes its own device's traffic, as a **Snake Server** (on
computers) it lets other devices connect to it. Both support Snakey. The
names used here and in the apps are in [GLOSSARY.md](GLOSSARY.md). How the
apps look and work follows [UI-GUIDELINES.md](UI-GUIDELINES.md).

| Platform | Folder | State |
| --- | --- | --- |
| Mac (macOS 26 or later) | `mac/` | first version: policies, tunnels, saved routers, activity, helper install |
| iPhone | | waits for a paid Apple developer account (Network Extension) |
| Android (12 or later) | `android/` | first version: policies with per-app routing, WireGuard, OpenVPN and Snakey tunnels, saved routers, activity |
| Windows (10 version 2004 or later, 11) | `windows/` | first version: the same pages as the Mac app, helper service install |
| Linux | | not started |
| Browsers | `browser/` | an extension for Chrome, Firefox and Safari that shows how the open site goes, adds it to a policy, and pauses Snake. To download for Chrome and Firefox: the newest `browser-` release on the [releases page](https://github.com/irisariuan/snake-app/releases) ([browser/README.md](browser/README.md)) |

## Mac

A Swift package. Xcode builds it from `mac/Xcode` where it is installed.

    cd mac
    swift test                      # the data layer
    sh scripts/bundle.sh            # builds build/Snake.app
    SNAKE_DEMO=1 build/Snake.app/Contents/MacOS/Snake   # sample data, no helper

- `Sources/SnakeKit`: data types and the client for the helper's local
  API (HTTP on the unix socket `/var/run/snake.sock`). No UI.
- `Extension`, `Sources/SnakeFlows`: the network extension (experimental;
  a transparent proxy, `NETransparentProxyProvider`, as a system
  extension). macOS asks it about every TCP connection, it asks the
  helper, which decides. It works beside the helper's virtual interface.
  It needs a paid Apple developer team:

      TEAM=<team id> SNAKED=<path to snaked> sh scripts/bundle.sh

  Then move `build/Snake.app` to `/Applications` and turn it on on the
  Helper page.
- `Sources/Snake`: the SwiftUI app. It uses the standard split view,
  toolbars, grouped forms and sheets, which is how Apple says to adopt
  Liquid Glass: the system draws the glass for navigation and controls,
  and the content stays plain.

`SNAKED=/path/to/snaked sh scripts/bundle.sh` puts the helper inside the
app, with the `snake` command and the `openvpn` program (for the
helper's OpenVPN server; its licence goes in
`Resources/openvpn-licence`) found next to it, as the core's
`scripts/build-mac-helper.sh` makes them; the Helper page then installs
it (macOS asks for an administrator password).

To download: `Snake.dmg` on the
[releases page](https://github.com/irisariuan/snake-app/releases) (Apple
silicon, macOS 26 or later). The workflow `mac-dmg`, run by hand on main,
builds it, signs it with the team's Developer ID certificate, has Apple
check it and publishes it (`scripts/dmg.sh`). A downloaded app updates
itself from that page: it looks once a day and installs a newer version,
signed by the same team, when it restarts or quits
(`Sources/Snake/AppUpdater.swift`). An app built by hand only says that
there is newer code.

The four apps share one version number, in the file `VERSION`. A release
with something new gets a new one first: `sh scripts/version.sh 0.4.0`
writes it into every app. A release that only fixes bugs keeps it, and
differs by its build number, which the release workflows make themselves.

The Snake Server page makes the Mac, or the Windows computer, a Snake
Server, as a router is: a Snakey server (pair a device by icons),
gateway mode for devices without an app, and an OpenVPN and a WireGuard
server that hand out profiles.

The Devices page shows each router and computer once, with
all that it does for this device: exits that go through it, a tunnel to it,
policies followed from it, and managing it. The rules that make one card of
a saved router, a computer and a tunnel are in
`mac/Sources/SnakeKit/DeviceCards.swift`, and the same in `DeviceCard.kt`
and `DeviceCards.cs`.

Managing works with computers of the same network, after pairing by icons:
their Snake Server page, pause, policies, profiles, tunnels, routers and
activity, as on the computer itself. A computer also says which devices may
manage it; a phone only manages others. A paired device may do almost
everything there, so it can also read that computer's tunnel keys and
activity.

### HTTPS interception

Snake can open the HTTPS connections to sites you list, show them live, and
record, block or change what is in them with content rules, in all four apps.
The same rules work on `http://` pages of those sites, which need no certificate.
Each policy has its own sites and content rules, in its MITM tab.
The switch, the certificate and the other options are in Settings (the
Default page on Android and Windows). Activity shows what goes through, and
which sites Snake left alone.
It is off by default. The device answers for those sites with a
certificate authority of its own, which you have to trust first (the
settings say how); its key never leaves the device. It is set on the device itself only,
not from a device that manages it.

Limits: apps that accept only their own site's certificate cannot be opened,
and Snake leaves them alone (or blocks them). Snake checks a site's
certificate against the ones the system trusts, and does not look up whether
it was revoked. With iCloud Private Relay, Snake does not see Safari's
connections. Most Android apps accept only the authorities that come with
Android, whatever the person installs.

#### Rules from requests

With live traffic on, a request in Activity has "New Rule…": choose Block,
Change or Fake, for this address or the whole site, and Snake writes the line
and adds it to the MITM tab of a policy. Under it stands what the rule would
have done with that request. "Test on a Request…" in the MITM tab does the
same with all rules of the tab, saved or not. Nothing is sent for a test.

What rules, extensions or you changed of a request or an answer stands above
its contents, line by line: red with − is what came, green with + is what was
passed on.

#### Fake responses

A `fake:` line in a policy's MITM tab has Snake answer a request itself. The
site gets nothing of it, and need not be reachable or exist. The tab has a
form for it, too.

```
fake:example.com/api;body:'{"ok":true}'
fake[status=404]:example.com/old
fake[status=302;header="Location: https://example.org/"]:example.com/go
fake[method=POST;delay=2s;type=text/html]:example.com;text:id=7;body:"<p>hi there</p>"
```

| Part | What it does | Without it |
|---|---|---|
| `SITE/path` | the site, and what is below the path | needed |
| `;text:` | only requests that contain it (`part=`, `regex=` as for `drop:`) | every request |
| `;body:` | the body | empty |
| `status=` | 200 to 599 | 200 |
| `type=` | the Content-Type | found out from the body |
| `header=` | `"Name: value"`, as often as you like | `Cache-Control: no-store` |
| `method=` | such as `GET`, `POST`, as often as you like | all |
| `param=`, `reqheader=` | only requests with this in the address or in a header, see below | all |
| `delay=` | waits first, one minute at most (`500ms`, `2s`) | at once |
| `vars=true` | `{url}`, `{host}`, `{path}`, `{query}`, `{method}` become the request's own | sent as written |
| `as=base64` | the body is base64: for pictures and other files | text |
| `app=` | only for this app (not on iPhone, which does not tell) | every app |

- A value with a space, a colon, a semicolon or a quotation mark goes in `""`
  or `''`. A backslash takes away the meaning of the character behind it
  (`\"`), and `\n`, `\r`, `\t` are a new line, a return and a tab.
- `drop:` lines come first, then the first `fake:` line that fits.
- It needs HTTPS interception to be on, and an app that does not accept Snake's
  certificate gets the site's own answer. On `http://` pages, which need no
  certificate, it works while the site can be reached.
- An app or helper older than this line does not load settings that have it.

#### Changing requests and answers

More lines for the MITM tab, beside `drop:`, `record:`, `replace:` and
`remove:`:

```
append:example.com;body:<script>alert(1)</script>
append:example.com/api;field:user.tags;value:new
replace:example.com/api;field:user.name;to:Bob
remove:example.com/api;field:items.*.ads
header:example.com;set:"User-Agent: Test"
header[in=download]:example.com;delete:Set-Cookie
rewrite:example.com/v1;to:/v2
rewrite:example.com/v1;to:example.net/v2
slow[delay=2s;speed=50KB]:example.com/video
drop[method=POST]:example.com/api
drop[param="id=1"]:example.com/api
replace[reqheader="X-Test: 1";respheader="Content-Type: text/html*"]:example.com;text:old;to:new
record[status=4xx]:example.com
```

- **Quotation marks:** a value with a space, a colon, a semicolon or a
  quotation mark goes in `""` or `''`, else the line is refused. `\"` and
  `\\` stand for themselves there, `\n` is a new line. In JSON `5`, `true`
  and `null` are values, `"5"` is a text, and `'{"a":1}'` an object.
- **Direction:** `header:` changes what the device sends, `append:` and
  `;field:` what the site sends, and `in=upload` or `in=download` says
  otherwise. `slow:` waits before the request and slows both ways.
- **Fields:** `;field:` changes one field of JSON and leaves the rest as it
  is: `items[0].price`, `items.*.price`, `'"a.b"'` for a name with a dot. A
  JSON document over 1 MB is not changed.
- **`method=` and `status=`** (`404`, `4xx`, `400-499`) go with each of these
  lines. A line with `status=` is about the answer.
- **`param=`, `reqheader=`, `respheader=`** go with each of these lines too:
  only requests with this parameter behind the `?` of the address or with this
  header, or only answers with this header (not with `fake:`). The value is the
  whole value: `id=1` is not `id=10`. `*` in it is any text, and with only the
  name any value will do. A line with several needs all of them.
- **`rewrite:`** asks the same site for another path: `/v1/a?x=1` becomes
  `/v2/a?x=1`, and `/v10` stays. `/old*` and `/new*` are for every path that
  begins so. Of several the first that fits counts. Its options are `method=`,
  `param=`, `reqheader=` and `app=`. With a site in front of the new path the
  request goes to that site, by the tunnel of the policy, and without the
  cookies and sign-in headers of the first one.
- **Limits:** a delay is one minute at most, and a site may give up on a
  waiting connection sooner. An iPhone does not tell which app asks, so
  `app=` does nothing there.
- An app or helper older than these lines does not load settings that have
  them.

### Working with a router

The Devices page shows the saved routers and the one on this network. An
exit can go through a saved router: on its network the router carries the
traffic and the Mac only tells it which of the router's offered policies
a connection follows; elsewhere the traffic goes there through the tunnel
to the router, or through the exit's own tunnels. The router never gives
its tunnel keys to the Mac. Pairing is one click: the
page shows the key fingerprint of the Snake router it found, and
"Save This Router…" saves that key.

## Rules that depend on what is open

All four apps apply the router's `if:` and `route:` rules (its README,
"Conditional rules"):

    if:or:(netflix.com, hulu.com);
    then:drop:or:(tracker.com, ads.com);
    else:route:or:(tracker.com, ads.com)

While this device has a connection to Netflix or Hulu, the two sites are
blocked; else they go where the policy sends its sites. The core decides
at each new connection, a router at each name lookup. Connections already
open stay as they are. `type=pretend` refuses at once here, `share=`
knows only `global`, and such a rule cannot be for one app (`app[tag=…]:`).

The same expressions work after a plain `drop:`, for every device and
whatever is open:

    drop:or:(tracker.com, ads.com)
    drop:and:(~ads, not:ok.com)

The second blocks names with "ads" in them, but not `ok.com`, also when
that is an alias of such a name. The usual options go with it
(`drop[blockDNS=true]:or:(…)`), and it may span lines while its
parentheses are open. It is for names: `asn:` and `cidr:` go on lines of
their own. An app or helper that is older than this rule does not load
settings that have it, so update Snake before you write one.

### Another server in place of a site's own

    redirect:old.example.com;to:new.example.com
    redirect:203.0.113.7;to:192.0.2.10

    app asks for old.example.com
              │
              ▼
    looks up new.example.com     through the tunnel of the policy with the
              │                  rule, with its kill switch
              ▼
    connects to new.example.com  the same way

- In front of `;to:` stands a site (with its subdomains; `=`, `*`, `~` and
  `/regex/` work as usual), an address or a range; behind it one full name
  or one address, without a port.
- The app does not notice and still says the old name. A secure site (HTTPS)
  therefore needs a certificate for the old name on the new server. This is
  not a web redirect: the address bar stays as it is.
- With HTTPS interception on for the old name, Snake asks the new server for the
  new name instead, for `https://` and `http://` pages. Then no such certificate
  is needed. On `http://` pages nothing proves who the server is.
- `!` and `drop:` rules come first. A `drop:cidr:` rule also counts for the
  new address. Where a rule leads is not redirected again, so two sites can
  be swapped.
- Only the name the app asked for counts, not what it is an alias of.
- Both names share their addresses now. A connection that says neither name
  goes by the redirected one, unless a rule of its own is about the other.
- It cannot lead to the device itself (127.0.0.1), and rule lists from files
  or addresses cannot contain it.
- An app or helper older than this rule does not load settings that have it,
  so update Snake on all of them before you write one.

`redirect[mode=connect]:` is the same rule. `mode=browser`, which sent the
browser to the other address, is gone: a rule that still has it is kept and
blocks its site, and its warning says so. To answer for a site yourself, write
a `fake:` line (HTTPS interception).

### Lookups of blocked sites

| Rule | Connection | Lookup of the name |
|---|---|---|
| `drop:ads.example.com` | blocked | goes where the other traffic goes: through the tunnel that takes it, else directly |
| `drop[blockDNS=true]:ads.example.com` | blocked | answered "no such name" on the device, nobody is asked |

The device learns a name's addresses from its lookups, and forgets them
after a while (10 minutes at the least). When it refuses every lookup, an
app that still has an old address can connect again after that. Reading
server names (`sniff_sni`) covers this for port 443.

It is for names only, not for `asn:` or `cidr:`. With a rule or policy for
some apps, a lookup is refused only when the device can tell which app
asked. Many systems have a service that asks for all apps.

### Addresses nobody looked up

Some apps connect to an address without looking up a name, so a site rule
has nothing to match. With `route[matchReverseDNS=true]:**.example.com` the
core asks DNS for the address's own (reverse) name and matches that too:

    app ──► 203.0.113.9          no lookup, no server name
              │  held for 2 seconds at most
              ▼
    its name: host.example.com   asked only through the policy's tunnel,
              │                  and it must lead back to the address
              ▼
    the rule matches: into the tunnel

- Many addresses have no such name, or only a general one of the hosting
  company. Where you know the addresses, `cidr:` and `asn:` are more exact.
- It is best effort: when the answer takes longer, that connection goes as
  without the option, and the next one can match. Do not rely on it as the
  only thing that keeps traffic in a tunnel.
- The policy needs a tunnel of its own to ask through. While none is up,
  nobody is asked. For a policy that a router carries, write the rule on the
  router.
- Private addresses are never asked about. `drop:` and `session:` rules do
  not take the option.
- Activity shows the name in a connection's details, as "Reverse DNS Name".
- An app or helper older than the option does not load settings that have it.

## Windows

To download: `Snake-windows-x64.zip` of the newest `windows-` release on the
[releases page](https://github.com/irisariuan/snake-app/releases). Unpack
it and start `Snake.exe`; the Helper page installs the helper. The app has
no certificate, so Windows may warn before the first start, and blocks it
where Smart App Control is on. It does not update itself. The workflow `windows-zip`, run by hand on main, builds and
publishes it.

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

`.\scripts\build.ps1 -Helper C:\path\snaked.exe` puts the helper,
`wintun.dll` (downloaded from wintun.net, signature checked) and
OpenVPN's own installer for the helper's OpenVPN server
(`helper\openvpn\OpenVPN.msi`, OpenVPN 2.7.10 from
swupdate.openvpn.org, signer and SHA-256 checked; `-NoOpenVPN` leaves it
out) in `build\Snake\helper`; the Helper page then installs it as a Windows
service after one administrator prompt. `-Arch arm64` builds for Arm.
`-Cli C:\path\snake.exe` adds the `snake` command for terminals in
`build\Snake\cli`. A helper with OpenVPN inside comes from the core's
`scripts\build-windows-helper.ps1`; a plain `go build ./cmd/snaked`
gives one with WireGuard and snakey only.

What the Windows app does not have: a tray icon (closing the window
keeps routing, because the helper is a service of its own; "Quit…" in
the app asks whether routing should stop), and dragging policies to
reorder them (the arrow buttons move them).

`dotnet build Snake -r win-x64 -p:Platform=x64 -p:CheckOnly=true` type
checks the app's C# on Linux or a Mac (the XAML compiler only runs on
Windows; the error from `MakePri.exe` at the end is expected there).

## Android

To download: `Snake.apk` of the newest `android-` release on the
[releases page](https://github.com/irisariuan/snake-app/releases) (Android
12 or later). It does not update itself; a newer one installs over it. The
workflow `android-apk`, run by hand on main, builds it, signs it with the
project's own key and publishes it.

A Gradle project (Kotlin, Jetpack Compose, Material 3 Expressive). The
routing core is the same Go code as on the Mac, built as a library
(`snakecore.aar`) and run inside the app's `VpnService`.

    cd android
    ./gradlew testDemoDebugUnitTest     # the data layer
    ./gradlew assembleDemoDebug         # sample data, no core, no VPN
    ./gradlew assembleFullDebug         # the real app, needs the core:

    # in a clone of snake-core (needs Go, the Android SDK and NDK):
    sh scripts/build-android.sh /path/to/snake-app/android/app/libs/snakecore.aar

- `demo` shows sample data and never opens a VPN
  (`sh scripts/pictures.sh <the APK> shots` takes pictures of every page on
  an emulator).
- `full` is the real app; `.github/workflows/android-apk.yml` builds it with
  the core inside.
- A policy has the tabs Rules (one list of apps, excluded apps, sites,
  networks by AS number, address ranges, and "Route all traffic") and
  MITM. Where it goes is an exit, chosen above its rules, also another
  one per profile: tunnels in priority order or a saved router, with a
  kill switch and leak protection. Exits are on the page of the tunnels,
  and Profiles has a table of what each policy does in each profile.
  Policies are numbered and tried in that order; folders keep them
  together. Tap a folder's name to close or open it; closed folders are
  remembered on the phone.
- Every change shows at once (switches, reordering, pause and resume,
  the profile choice, editors' Save and Delete): the app does not wait
  for the core. When the core refuses a change, it is undone and a
  dialog ("Could not save", "Could not pause") says why.
- A running tunnel can be restarted (the round arrow on the Overview and
  Tunnels pages, or "Restart tunnel" on its page): it shows "Restarting…"
  at once while the core drops the connection and makes it again
  (`POST /v1/tunnels/{id}/restart`, snake-core PR 27). A tunnel no policy
  uses is not running, so it has no restart button.
- The notification shows what Snake is doing, as the Mac's menu bar icon
  does: routing, at home, connecting (or restarting), a tunnel with a
  problem, or paused, each with its own icon. The Pause tile's subtitle
  says the same in a word or two.
- A refused save offers "Edit again", which reopens the editor with what
  was typed. A second refusal waits behind the first dialog.
- Folders can be in folders (a folder's "Inside" choice). Settings come
  from the innermost folder outward, then the global ones; a folder that
  is off turns off all inside it. Needs snake-core with folder `parent`
  and `at` (PR 30).
- Reorder shows folders as rows: the arrows step a policy through its
  folder, out of it at either end and into the next folder; a folder's
  arrows move the whole folder (the Mac's drag rules, as steps).
- Apps are matched by package name: a policy's app list holds `id:` rules.
  Android tells a VPN app only the uid of a connection's owner, so the
  core's rules by process name, process id and parent program do not
  exist here. Rules by file location (`folder:`, `exact:`, `where:`)
  match the path of the app's base APK, which the service sends to the
  core next to the package name (needs a core that reads it).
- Rules are typed in two boxes, Apps and Sites and addresses, one rule
  per line in the Mac app's format (`app:id:<package>`, `!app:...`,
  `example.com`, `asn:13335`, `cidr:203.0.113.0/24`, `# comment`). The
  core's rule checker (`POST /v1/rules/check`, snake-core PR 25) colours
  each line, marks a line that needs fixing with a wavy underline and
  says why under the box, and suggests rule words, sites seen lately and
  installed apps (by package name or label) in a menu under the box.
  The keyboard's own corrections are off in these boxes. A line the core
  refuses stops Save with "Could not save" and the line. Comments and
  blank lines help while editing; the policy keeps only the rules. With
  an older core the boxes show plain text without suggestions.
- An app line may name its app for site lines, so a policy takes only
  some sites of it: `app[tag=web;route=false]:id:com.android.chrome` in
  Apps, `app[tag=web]:youtube.com` in Sites and addresses. A site line
  may also name its app itself: `app:(id:org.mozilla.firefox):example.com`.
  The same on the Mac and on Windows; the iPhone keeps such lines but
  they never match there. Needs snake-core PR 109.
- On a computer `app:children:` also covers the programs an app starts, and
  what those start, with no limit. `app:children[depth=2]:name:code` goes
  only that many steps down: 1 is what the app starts itself, 2 also what
  those start. Every program in between is a step, a shell too. Phones
  cannot see which program started another. Needs snake-core PR 214.
- "Copy this router's policies" (on the page of a router, on that router's
  network) needs a router whose Snake version offers its policies to
  the app.
- Android itself owns the whole-device kill switch: Settings > Network >
  VPN > snake > "Always-on VPN" and "Block connections without VPN". The
  app can only open that page. A policy's own kill switch works inside
  the app, as on the Mac.
- WireGuard and OpenVPN tunnels. OpenVPN is the OpenVPN 3 library inside
  the core; `build-android.sh` builds what it needs (OpenSSL, LZ4) for
  Android the first time, which takes a few minutes.
- Snakey tunnels come from a server's invite (Tunnels > Add tunnel >
  From a Snakey invite). The tunnel's page shows the pin and the Mamba
  key to give the server's owner, and lets you pick the protocol
  (Automatic, Mamba, Viper or Boa) and, for Mamba, kernel UDP offload
  (on by default; off writes `"no_offload": true`, needs snake-core
  PR 20). They need a core with snake-core
  PR 19, which keeps each of the tunnel's own connections out of the
  VPN; an older core says it cannot run them.
- Pause: Overview > Pause (5 or 30 minutes, 1 hour, until you resume),
  the routing notification (Pause 30 min / Resume) and the Quick
  Settings tile "Pause Snake". While paused everything goes out
  directly, kill switches too; tunnels stay connected. Needs snake-core
  PR 21.

