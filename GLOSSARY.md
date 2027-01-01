# Words of Snake

The names the apps, the router page and the documents use. One thing has
one name, the same everywhere.

```
                    Snake App
        ┌───────────────┴───────────────┐
   Snake Client                    Snake Server
   routes this device's            lets other devices connect
   own traffic                     and routes their traffic
        │                               ▲
        └────────── connects to ────────┘
              Snakey (both speak it),
              WireGuard or OpenVPN
```

## The two modes

| Name | What it is |
|---|---|
| **Snake App** | Snake on a device: the apps for Mac, Windows, iPhone and Android, the commands on Linux, and Snake on a router. |
| **Snake Client** | The mode in which the Snake App routes the traffic of its own device, by its policies and through its tunnels. It connects to a Snake Server, or to any other VPN server. |
| **Snake Server** | The mode in which the Snake App lets other devices connect to it and routes their traffic by its policies. |

A device can use both modes at the same time: a Mac at home serves a phone
and routes its own apps.

| | Snake Client | Snake Server |
|---|---|---|
| Mac, Windows, Linux | yes | yes |
| iPhone, Android | yes | no, they only manage one on a computer |
| Router | yes, for its network: it connects through its tunnels | yes |

In the apps, "mode" alone means one of these two. "Gateway mode" (a part of
the Snake Server, for devices without an app) and the command `snake mode`
keep their names.

## Snakey

| Name | What it is |
|---|---|
| **Snakey** | The family of tunnel protocols that both modes support: Mamba, Krait, Cobra, Viper, Boa. It is a project of its own and works without Snake. |
| **Snakey tunnel** | A tunnel of a Snake Client that uses Snakey. |
| **Snakey server** | What a Snakey tunnel ends at: the Snakey part of a Snake Server, or a computer with only the `snakey` program. |
| `snakey` | The command and program, always in small letters. So are `snakey-invite:` and `snakey-device:`. |

A Snake Server is more than its Snakey server: devices also connect to it
with WireGuard or OpenVPN, or use it as their gateway.

## Other names

| Say | Not | Because |
|---|---|---|
| device (one that connects to a Snake Server) | client | "Client" is the Snake Client. The firmware's own "VPN Client" page on a router keeps its name. |
| Snake router | snake router, home router | A router with Snake on it. Once saved in the app it is a **saved router**. |
| Alone, With My Router | isolated, connected | How a Snake Client works on the network of a saved router: with its own tunnels, or leaving the traffic to the router. This is a setting of the Snake Client, not a mode. |
| computer you manage | server, client | Managing Snake on another computer is apart from both modes. |
| home device | server, hub | The computer (later also a router) through which Windows and Android devices sync their policies. It only keeps them, locked, and cannot read them unless it syncs too. Not finished yet: no app offers it. |

In code, settings files and the helper's API the older words stay
(`isolated`, `connected`, `clients`), so that older and newer versions
understand each other.

The words for the parts of a rule (command, option, site, part, value), with every
command and option, are in
[RULES.md of snake-core](https://github.com/irisariuan/snake-core/blob/main/RULES.md).
Version 2 of the rules is named **Hiss**. Its words, with every
trigger, fact and action, are in
[GLOSSARY.md of snake-hiss](https://github.com/irisariuan/snake-hiss/blob/main/GLOSSARY.md).

The translations of these names are in [i18n/README.md](i18n/README.md).
