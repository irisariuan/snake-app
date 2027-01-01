# Snake

Snake decides, for every connection of your device, which way it goes: directly,
through a VPN, or nowhere. You say it once in a **policy**, such as "Netflix goes
through my US tunnel" or "this app only through the office".

```
                      your policies
 apps ──▶ Snake ──┬── "bank.example: directly" ──────────▶ internet
                  ├── "netflix.com: by the US exit" ─────▶ tunnel ──▶ internet
                  └── "ads.example: blocked" ────────────▶ ✕
```

This repository has the apps. All of them use the same routing engine,
[snake-core](https://github.com/irisariuan/snake-core), and they work alone or
together with [Snake on a router](https://github.com/irisariuan/snake).

## Get it

| System | Needs | Download |
|---|---|---|
| **Mac** | Apple silicon, macOS 26 | `Snake.dmg` of the newest `mac-` [release](https://github.com/irisariuan/snake-app/releases) |
| **Windows** | Windows 10 version 2004 or 11, 64-bit x86 | `Snake-windows-x64.zip` of the newest `windows-` [release](https://github.com/irisariuan/snake-app/releases) |
| **Android** | Android 12 | `Snake.apk` of the newest `android-` [release](https://github.com/irisariuan/snake-app/releases) |
| **iPhone, iPad** | iOS 26 | TestFlight, for the project's own testers |
| **Chrome, Firefox** | The app for Mac or Windows | The newest `browser-` [release](https://github.com/irisariuan/snake-app/releases). [How to install it](browser/README.md#install) |
| **Linux** | | [The `snake` command](https://github.com/irisariuan/snake-core/blob/main/docs/COMMAND.md); there is no app |

Then follow [Get started](docs/GET-STARTED.md).

## Documents

**For everybody**

| I want to | Read |
|---|---|
| Install Snake and make a first policy | [docs/GET-STARTED.md](docs/GET-STARTED.md) |
| See what Snake can do, and on which device | [docs/FEATURES.md](docs/FEATURES.md) |
| Look into HTTPS connections, block or change parts | [docs/HTTPS.md](docs/HTTPS.md) |
| Write rules | [RULES.md](https://github.com/irisariuan/snake-core/blob/main/RULES.md) in snake-core. Version 2 (Hiss): [LANGUAGE.md](https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md) and [GLOSSARY.md](https://github.com/irisariuan/snake-hiss/blob/main/GLOSSARY.md) in snake-hiss |
| Know what a word means | [GLOSSARY.md](GLOSSARY.md) |

**For developers**

| I want to | Read |
|---|---|
| Build an app | [docs/BUILD.md](docs/BUILD.md) |
| Release the apps | [docs/RELEASE.md](docs/RELEASE.md) |
| Design a page or a setting | [UI-GUIDELINES.md](UI-GUIDELINES.md) |
| Translate | [i18n/README.md](i18n/README.md) |
| Work on the iPhone app | [ios/README.md](ios/README.md) |
| Work on the browser extension | [browser/README.md](browser/README.md) |

## Change these documents

The documents live beside the code. A change that alters what the app does, a
setting, or a build step changes its document in the same pull request. The
[wiki](https://github.com/irisariuan/snake-app/wiki) is a copy that is made after
each merge, so edits there are lost.
