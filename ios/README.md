# Snake for iPhone and iPad

The Snake App for the iPhone, as a Snake Client: the same policies and tunnels as
the Mac app, with iOS 26's design (standard SwiftUI components, so the
tab bar and navigation bars are Liquid Glass and the lists stay plain
content).

| Folder | What |
| --- | --- |
| `App/` | The app (SwiftUI): Overview (with Settings and Diagnostics in its bar), Policies, Exits, Devices (routers and computers, each once), Activity |
| `Tunnel/` | The packet tunnel extension the system starts when Snake is on |
| `Widgets/` | The widget extension: widgets, controls for Control Center, and the countdown on the Lock Screen and in the Dynamic Island while Snake is paused |
| `Focus/` | The Focus filter's extension: leaves the profile a Focus asks for in the app group, where `Tunnel/` picks it up |
| `../browser/` | The Safari extension: the target `SnakeSafari` takes it from there |
| `Shared/` | What the app and the widget extension both compile |
| `Kit/` | Swift package `SnakeMobile`: what both share (uses `SnakeKit` from `../mac`) |
| `Support/` | Entitlements and the extension's Info.plist |
| `scripts/` | Building the core, CI builds, Simulator pictures |

## How it works

The system routes all traffic into the tunnel extension
(`NEPacketTunnelProvider`). The routing core (Go, from
[snake-core](https://github.com/irisariuan/snake-core), built with gomobile into
`Kit/Frameworks/Mobile.xcframework`) decides each connection by the
policies: through one of the device's own tunnels, directly, or blocked.
The app talks to the core in the extension while Snake is on, and to its
own copy of the core while it is off, so policies and tunnels can always
be edited.

While Snake is on, the extension looks at the core's status twice a
minute and notifies when a problem lasts: traffic that goes out directly
or does not get through because a tunnel is down (after two minutes), and
a tunnel whose traffic another one carries (after ten). When iOS stops
the VPN by itself, that is told too, unless it is on again within two
minutes. A crash of the extension cannot be told: nothing of Snake runs
then. The rules are in SnakeKit's `ProblemWatch`; the app asks for the
permission and hands the extension the translated words.

## Build

```sh
sh scripts/build-core.sh ../../snake-core   # needs Go; once, and after core changes
open Snake.xcodeproj
```

Without the core the app builds and its screens work (the Simulator
shows them; `SNAKE_DEMO=1` in the scheme's environment gives sample
data), but nothing is routed.

## What needs the paid Apple Developer Program

Routing on a real iPhone. Apple's Network Extensions capability is not part of a free
account ([supported capabilities](https://developer.apple.com/help/account/reference/supported-capabilities-ios)),
and the Simulator has no VPN support. With a paid team:

1. In Xcode, select the project. For each of these targets, choose the team under
   Signing & Capabilities. Signing is set to automatic, so Xcode registers the ids.

   | Target | App id |
   |---|---|
   | `Snake` | `com.ariuan.snake` |
   | `SnakeTunnel` | `com.ariuan.snake.tunnel` |
   | `SnakeWidgets` | `com.ariuan.snake.widgets` |
   | `SnakeFocusFilter` | `com.ariuan.snake.focus` |
   | `SnakeSafari` | `com.ariuan.snake.safari` |

   The entitlement files in `Support/` ask for the app group `group.com.ariuan.snake`,
   the packet tunnel and iCloud.
2. Run it on the iPhone. The first time Snake is switched on, iOS asks to allow a VPN
   configuration.

## TestFlight

Usually the workflow `testflight` does this ([how to release](../docs/RELEASE.md)). By hand:

```sh
sh scripts/build-core.sh ../../snake-core
TEAM=<team id> sh scripts/testflight.sh archive   # builds, signs, registers the ids
TEAM=<team id> sh scripts/testflight.sh upload
```

This needs Xcode 27 or later with the paid account's team. If Xcode says
the team has no devices, connect an iPhone and run Snake on it once.

Before the first upload, make the app's record in App Store Connect
(Apps > + > New App, bundle ID `com.ariuan.snake`; the id is in the list
after the first `archive`). Builds are marked TestFlight Internal Only:
up to 100 people of the App Store Connect team can test them
([Apple](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers)).
Outside testers need Apple's review, and
[guideline 5.4](https://developer.apple.com/app-store/review/guidelines/#vpn-apps)
allows VPN apps only from developers enrolled as an organization.

Encryption: `ITSAppUsesNonExemptEncryption` is `NO` in
Support/App-Info.plist, the account owner's answer (2026-12-24), so App
Store Connect does not ask for each build. Snake does bring its own
(OpenSSL, WireGuard, snakey), all published standard methods. For those
Apple wants
[only a French declaration](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/),
and only for the App Store in France. The owner has to answer again
before a release there, or when Snake gets encryption that is not a
published standard.

## Limits

- Rules by app: iOS only tells a tunnel which app a connection belongs
  to on managed devices
  ([TN3134](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)).
  The rule editor does not suggest them and strikes such lines through
  (Kit PhoneRules); the policy keeps them for computers. A policy with
  an `app:` line (without `route=false`) covers only apps, so nothing in
  it works on an iPhone.
- Apple describes claiming all traffic and sending part of it on
  directly as an unsupported use of packet tunnels
  ([TN3120](https://developer.apple.com/documentation/technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers));
  it is what split routing by site needs. Fine on your own devices; an
  App Store review may object.
