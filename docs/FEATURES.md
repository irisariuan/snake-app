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
| Rules in version 2 (Hiss) | yes | yes | yes | yes |
| Snake Server | yes | yes | no | no |
| Manage another computer | yes | yes | yes | yes |
| Be managed by another device | yes | yes | no | no |
| Sync with iCloud | yes | no | no | yes |
| Browser extension | Chrome, Firefox, Safari | Chrome, Firefox | no | Safari |
| Quick access | menu bar, widgets, Control Center, Shortcuts, Focus | notification area | notification, Quick Settings tile, long press on the icon | widgets, Control Center, Shortcuts, Focus |
| `snake` in a terminal | yes | yes | no | no |

The `snake` command: on a Mac, install it under Diagnostics > Helper. On Windows it is
`cli\snake.exe` in the app's folder.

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

### Rules in version 2

A policy and a rule list say in which version of the rule language they are written. New
ones start in version 1. **Rule Language** above the rules changes it. Version 2 is
[Hiss](https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md), a language with
conditions, constants, variables and functions:

```
@rules 2

example.com                          # this site, with everything below it
ads.example.com -> drop              # blocked
app("curl") and port == 22 -> drop   # only this app, on this port
```

- **From 1 to 2,** Snake converts the rules and shows them first, with notes where
  something is not quite the same. A rule that has no form in version 2 becomes a comment
  and does nothing, so Snake asks before you use such a text.
- **From 2 to 1** nothing is converted. You get the old rules back until you save. After
  that, only a text without rules can go back.
- **Rules by the clock:** `on time(22:00) -> turn_on("Work VPN")` turns a policy on, and
  `turn_off("…")` off, in the time zone of the device. They run while Snake routes, on a
  phone while its VPN is on. What was due before that is not done later. After sleep, Snake
  does what was due in the last 24 hours at most. If your devices sync the switches of
  policies, a rule on one device switches them on all. Windows notices a new time zone
  after a restart of Snake.
- **Format** puts a text in version 2 in the usual form.
- A policy in version 2 can use rule lists in both versions, one in version 1 only those
  in version 1.
- The **MITM** tab is always in the same version as the policy's other rules: Snake converts
  and shows both together. MITM rule lists stay in version 1, so a policy in version 2 cannot
  use them: copy their rules into the tab.
- The Rule Lists page shows both kinds of lists together. *Used In* in a new list in version 1
  chooses the tab of a policy it is for, and a list read from a file or the web opens for the tab
  that can use more of it.
- Single rules in version 2 cannot be only on this device, but the whole policy can.
- On iPhone and iPad, `app("…")` never matches.

#### Version 2.1

The apps offer version 2.1 in place of version 2. It is newer than the release of 1 January
2027, and on a computer the helper has to know it too: with an older one the app offers
version 2. **Update Snake on all your devices first.** A policy in version 2.1 has one text:

```
@rules 2.1

example.com                     # goes where the policy sends it

@place mitm {
  shop.example.com              # opened for HTTPS interception
  shop.example.com/ads -> drop
}
```

- **One tab.** The MITM rules stand in `@place mitm { }`, so the **MITM** tab is gone. What
  else it had is below the rules, and a line above them says how many rules open HTTPS.
- **A policy in version 2** is shown as one text too, and saved that way only once you change
  its rules. Where a rule would mean something else, the policy keeps its two tabs, and
  **Use version 2.1…** (Android: **Change to version 2.1…**, Mac, iPhone and iPad: **Rule
  Language**) shows the result first. Except on Android, it also keeps them while its MITM
  rules wait for your yes: say yes or take them out before you change the version. On Android
  they go on waiting in the new text.
- **Rule lists** can have MITM rules. Each policy asks once before it uses those of a list,
  and again when other ones come. Until then, the ones from before go on.
- **Pasted rules** that begin with `@place mitm` become such a block.
- **Route all traffic** goes on with the rules in `@place mitm { }` and no others.
- On Mac, iPhone and iPad, a device with an older Snake stops syncing when a policy or rule
  list is in version 2.1, until you update it there.

An exit can choose its tunnel by order or by what was measured, and can want a
certain country. [What Snake asks other servers for that](https://github.com/irisariuan/snake-core/blob/main/docs/ARCHITECTURE.md#what-the-core-sends-by-itself).

**Show Path** in the menu of a policy, an exit or a tunnel (a button on Windows) shows
which routers and servers its connections pass now, and which of them are skipped.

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
- The router must first **offer** a policy, on its own page. Then an exit can use it.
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

First let other devices manage it, on that computer's **Devices** page. Then pair with it
from a device on the same network, by icons. You see and change its
policies, profiles, tunnels, routers, activity and Snake Server from here.

A paired device can do almost everything there. **It can also read that computer's
tunnel keys and activity.** It cannot change HTTPS interception or see what is inside
intercepted connections. Each computer shows which devices may manage it.

## Extensions

An extension is a small script in JavaScript, under **Extensions**. How to write one:
[RULES.md, Extensions](https://github.com/irisariuan/snake-core/blob/main/RULES.md#extensions).

| It runs | For |
|---|---|
| When a rule of a policy asks it | Whether the policy takes a connection |
| When a MITM rule asks it | Changing or blocking requests, answers and WebSocket messages |
| When a rule in Hiss uses a name of it (from version 2.1 of Hiss on) | A condition of your own, or starting rules with a trigger |
| By itself, every few minutes or longer | A timer that you switch on when you allow it |

- Each device asks you before it runs an extension, and again when its code changes.
- **Only watch**, in the same question, lets it run without changing anything. Its log then
  says what it would have done. To change it later, choose **Permissions…**.
- Timers, WebSocket messages and Only watch are missing while Snake's helper is older than
  the app.

## iCloud

On Mac, iPhone and iPad, Snake can keep policies, exits, folders, rule lists,
extensions, profiles and the encrypted DNS settings the same. It is off until you
switch it on.

- Everything is locked before it leaves the device. The key for that is in your iCloud
  Keychain, which must be on.
- **Tunnels stay on their device** unless you save one in iCloud.
- **Keep something on one device:** a policy, folder, rule list, extension, profile or exit
  has **Sync** in its settings and in its menu: all devices, or only this one. If your
  other devices have it already, Snake asks whether they keep their version or lose it.
  Those that keep it go on with a version of their own, which comes back here when you delete
  the one here. The list says what is only on this device. Syncing it again asks which
  version counts, when they differ. The encrypted DNS settings have one switch for all of them.
- **Add rules on one device:** under the sites, apps and MITM rules of a synced policy,
  **Only on This Mac** (or iPhone, iPad) takes rules that stay there. They are added to the
  others. Exceptions that you add there do not count on your other devices. Snake refuses to
  save when the rest would mean something else there: a synced app whose sites are all only
  here (the others would take the whole app), synced sites whose apps are all only here,
  MITM rules left with no traffic, or a rule that uses the tag of an app that is only here. If another device deletes the
  policy, these rules stay as a policy of this device, switched off. They do too when another
  device changes the policy to version 2 of the rules; its apps stay in the policy, unless
  the change moved all shared apps into the rules.
- Keep Snake at the same version on all your devices. One with an older Snake may not know
  rules that you wrote on a newer one. It then takes nothing from iCloud and sends
  nothing there, keeps its own policies and says that it may need an update.
- A rule list that another device changed to version 2 stays as it was for your policies in
  version 1, under a name of its own.
- What an extension stores in iCloud goes there also when the extension itself is only on one
  device, if you allowed that.
- If a synced policy uses a list, extension or exit that only this device has, Snake asks.
  Until you choose, your other devices go on with the version of the policy they have.
- Each device asks before it runs an extension that came from another one.
- New MITM rules from another device wait for your yes in the **MITM** tab. Until then this
  device goes on with the rules you agreed to before. **Accept Incoming MITM Rules** in the
  settings uses them at once instead, see [HTTPS.md](HTTPS.md#rules-from-elsewhere).

## Pause

**Pause** sends everything out directly, for 5 or 30 minutes, an hour, or until you go on.
Kill switches do not block then. The tunnels stay connected.

## Browser extension

Its button shows how the open site goes, adds it to a policy, and pauses Snake. It
gets no tunnel keys and no activity.

| Browser | Switch it on |
|---|---|
| Chrome, Firefox | [Install it](../browser/README.md#install), then allow the browser under **Browser Extension**: on the Mac in Settings, on Windows on the page Policies > Default |
| Safari | It comes with the app. Switch it on in Safari's settings |

It can also tell Activity what a page loads. That is off
until you switch it on in the extension. [More about it](../browser/README.md).

## Privacy options that reach other policies

An exit can block DNS over TLS, known DNS over HTTPS, QUIC and IPv6. A policy that names
no apps blocks these for every app, before it looks at the site. So they are blocked for
the policies below it too, also when their own switch is off. The switch then says
"Still blocked because of a policy higher in the list" and names it.
An exit can have policies above and below that one. Then it also says which are blocked:
"Still blocked for “Work” because of …".

```
  1  Video      Block QUIC off   takes its sites first: QUIC works
  2  Streaming  Block QUIC on    names no app: blocks QUIC from here on
  3  Work       Block QUIC off   still blocked, because of Streaming
```

A policy that names apps blocks them only for those apps, and nothing is said elsewhere.
The other privacy options are only about a policy's own traffic. All of this counts while
the policy is on and its traffic goes through a tunnel.

## Lookups of names (DNS)

Snake answers the lookups of the device's apps. That is how it knows which site an
address belongs to. A lookup goes the way of the policy that takes the name, so it does
not leak past the tunnel.

- **A blocked site** can still be looked up. With `drop[blockDNS=true]:ads.example.com`
  the device answers "no such name" itself, and nobody is asked.
- **An app with its own encrypted DNS** hides its lookups. Snake can block that, or
  read the site's name at the start of the connection (port 443).
- **An address nobody looked up** has no name. `route[matchReverseDNS=true]:**.example.com`
  asks for its reverse name, only through the policy's tunnel, and holds the first connection for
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
| Windows | goes on | Snake asks whether routing should stop. If so, it stays off until you press **Start routing** |
| Android, iPhone | goes on | switch it off on the Overview |

## Limits of each system

- **Android:** the whole-phone kill switch belongs to Android: Settings > Network > VPN
  > Snake > "Always-on VPN" and "Block connections without VPN". A kill switch of an
  exit works inside Snake. Android names only the app behind a connection, so rules by
  process or parent program do not exist there.
- **iPhone:** no rules for apps. A policy with a rule for an app does nothing there,
  not even for its sites.
- **iPhone, Mac:** Snake asks iCloud Private Relay to stay off. Where it stays on, Safari's connections are hidden from Snake.
- **Windows:** most programs let the system look names up, so a policy for apps does not
  see whose lookup it is. If no other policy takes the name, "Other lookups go" on the
  Default page says which way it goes.
- **An older Snake** does not load settings with a rule it does not know. Update all
  devices before you use a new kind of rule.
