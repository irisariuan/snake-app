# Snake Lab

An experiment, not part of Snake: can an iPhone tell the VPN which app a
connection belongs to? It stays on its own branch and never goes to
`main` or TestFlight.

```
App opens a connection
   │
   ├─► FilterData (content filter): sees the app
   │      └─► FilterControl (its helper): writes "app, address, port" to notes.jsonl
   │                                                   │
   └─► Tunnel (packet tunnel): sees address and port ◄─┘ matches the two
```

It measures which app names the filter gets, whether the tunnel has them
before the connection's first packet and its first data, and how often
address and port alone name the right app. Every connection is allowed
and goes out directly; nothing waits for the tunnel's answer.

- `AppMatch`: the matching and the numbers, plain Swift. Its tests also
  run on Linux (`swift test`).
- Own bundle ids (`com.ariuan.snakelab…`) and app group, so the installed
  Snake app and its settings are not touched. Only one VPN runs at a
  time: turn Snake off first.

## Install

Only a development build works. Apple allows a content filter outside
supervised iPhones only for apps signed with `get-task-allow`, see
[NEFilterManager](https://developer.apple.com/documentation/networkextension/nefiltermanager).

1. `sh ../scripts/build-core.sh <path to snake-core>` (the tunnel uses
   Snake's routing core from `../Kit`).
2. Open `SnakeLab.xcodeproj`, choose the paid team for all four targets
   (or set `DEVELOPMENT_TEAM` in the project), choose the iPhone, Run.
3. In the app: Start, allow the filter and the VPN, Open 20 Test
   Connections, The Same with Safari, use other apps, Share Results.
4. When done: Remove from This iPhone, then delete the app.

## What the numbers rest on

- In Apple's kernel a TCP connection is announced to the filter when it
  opens and its first packet goes out without waiting; only its data
  waits for the filter (`cfil_sock_attach` in `tcp_usr_connect`,
  `cfil_sock_data_out` in `sosend`). A tunnel that answers TCP itself, as
  Snake's core does, can therefore wait for the app's name before it
  connects onward.
- Names are matched through the lookups the tunnel answers. A name the
  iPhone looked up elsewhere (an app's own encrypted DNS) cannot match.
- A local port is certain. "By address only" counts every app whose
  connection to that address and port lies within 5 seconds.
