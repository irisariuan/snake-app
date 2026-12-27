# What Snake can do

```
              Snake App
      ┌───────────┴───────────┐
 Snake Client            Snake Server
 routes this device      other devices connect to it
```

Both modes can be on at once. The words are explained in the
[glossary](../GLOSSARY.md).

## What works where

| | Mac | Windows | Android | iPhone |
|---|---|---|---|---|
| Policies for sites, addresses and networks | yes | yes | yes | yes |
| Policies for apps | yes | yes | yes, by package or file | no: iOS does not tell which app asks |
| WireGuard, OpenVPN, Snakey tunnels | yes | yes | yes | yes |
| Work with a Snake router | yes | yes | yes | yes |
| HTTPS interception, live traffic | yes | yes | yes, [few apps allow it](HTTPS.md#limits) | yes |
| Extensions (JavaScript rules) | yes | yes | yes | yes |
| Snake Server | yes | yes | no | no |
| Manage another computer | yes | yes | yes | yes |
| Be managed by another device | yes | yes | no | no |
| Sync with iCloud | yes | no | no | yes |
| Browser extension | Chrome, Firefox, Safari | Chrome, Firefox | no | Safari |
| Quick access | menu bar, widgets, Shortcuts, Focus | notification area | notification, Quick Settings tile, long press on the icon | widgets, Control Center, Shortcuts, Focus |
| `snake` in a terminal | yes | yes | no | no |

Which rules work on which device is in
[RULES.md](https://github.com/irisariuan/snake-core/blob/main/RULES.md#where-each-rule-works).
The apps speak English, Simplified and Traditional Chinese, Japanese and Korean, and
follow the language of the system.

## Policies, exits and profiles

| | What it is |
|---|---|
| **Policy** | What is meant: sites, addresses, apps. The first one that fits wins |
| **Exit** | Where it goes: tunnels in an order, or a router. Policies share it |
| **Folder** | Keeps policies together. When it is off, all in it is off |
| **Profile** | Which policies are on, and by which exit they go. You switch between them by hand, by the router you are at, or with a Focus on Apple devices |
| **Rule list** | Rules that several policies use. It can come from a web address |

An exit can choose its tunnel by order or by what was measured, and can want a
certain country. [What Snake asks other servers for that](https://github.com/irisariuan/snake-core/blob/main/docs/ARCHITECTURE.md#what-the-core-sends-by-itself).

## With a router

When you save a Snake router in **Devices**, an exit can go through it:

```
 at home     device ──▶ router ──▶ the router's tunnel      the device only says which
 elsewhere   device ──▶ tunnel to the router ──▶ router     policy a connection follows
                    └─▶ or the exit's own tunnels
```

- The router never gives its tunnel keys to the device.
- Before you save it, the page shows the fingerprint of the router's key. From then
  on Snake knows it by that key.
- You can **copy** policies of the router, or **follow** them: then changes on the
  router arrive on the device.

## Snake Server

On a Mac or a Windows computer, **Devices > Snake Server** lets other devices connect:

| Way | For |
|---|---|
| Snakey | Devices with Snake. They pair by icons |
| WireGuard, OpenVPN | Devices with any such app. Snake writes a profile for each |
| Gateway mode | Devices without an app, such as a TV or console, on the same network |

Their traffic follows the policies of this computer. A policy can be for one of them.

## Manage another computer

Pair with a computer on the same network, by icons. You then see and change its
policies, profiles, tunnels, routers, activity and Snake Server from here.

A paired device can do almost everything there. **It can also read that computer's
tunnel keys and activity.** It cannot change HTTPS interception or see what is inside
intercepted connections. Each computer shows which devices may manage it.

## iCloud

On Mac, iPhone and iPad, Snake can keep policies, exits, folders, rule lists,
extensions, profiles and the encrypted DNS settings the same. It is off until you
switch it on.

- **Tunnels stay on their device** unless you save one in iCloud. Then its key, user
  name and password are locked before they leave the device. The key for that is in
  your iCloud Keychain.
- Each device asks before it runs an extension that came from another one.

## Browser extension

Its button shows how the open site goes, adds it to a policy, and pauses Snake. It
gets no tunnel keys and no activity. Allow it under **Browser Extension**: in the Mac app's Settings, on Windows on the page
Policies > Default. In Safari you switch it on in Safari's own
settings.

**Not released yet** (after 0.4.0): it can tell Activity what a page loads. That is off
until you switch it on in the extension. [More about it](../browser/README.md).

## Lookups of names (DNS)

Snake answers the lookups of the device's apps. That is how it knows which site an
address belongs to. A lookup goes the way of the policy that takes the name, so it does
not leak past the tunnel.

- **A blocked site** can still be looked up. With `drop[blockDNS=true]:ads.example.com`
  the device answers "no such name" itself, and nobody is asked.
- **An app with its own encrypted DNS** hides its lookups. Snake can block that, or
  read the site's name at the start of the connection (port 443).
- **An address nobody looked up** has no name. `route[matchReverseDNS=true]:…` asks for
  its reverse name, only through the policy's tunnel, and holds the first connection for
  2 seconds at most. Many addresses have no such name, so do not rely on it alone.

## Where the settings are

| | Mac | Windows | Android | iPhone |
|---|---|---|---|---|
| DNS | Policies > Default | Policies > Default | the gear at the top | the gear on Overview, then Default |
| HTTPS interception | Settings (⌘,) | Policies > Default | the gear at the top | the gear on Overview |
| The helper | Diagnostics > Helper | Helper | none: the app routes itself | none |

## When routing stops

| | You close the window or app | You quit Snake |
|---|---|---|
| Mac | goes on, with the icon in the menu bar. Without that icon, closing quits | stops, until you open Snake again |
| Windows | goes on | Snake asks whether routing should stop |
| Android, iPhone | goes on | switch it off on the Overview |

## Limits of each system

- **Android:** the whole-phone kill switch belongs to Android: Settings > Network > VPN
  > snake > "Always-on VPN" and "Block connections without VPN". A kill switch of an
  exit works inside Snake. Android names only the app behind a connection, so rules by
  process or parent program do not exist there.
- **iPhone:** no rules for apps. A policy that has only app rules does nothing there.
- **iPhone, Mac:** with iCloud Private Relay, Safari's connections are hidden from Snake.
- **Windows and Mac:** many programs let the system look names up for them, so such a
  lookup counts as the system's. "Other lookups go" says which way those take.
- **An older Snake** does not load settings with a rule it does not know. Update all
  devices before you use a new kind of rule.
