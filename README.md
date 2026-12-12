# snake-app

The apps for [snake](https://github.com/irisariuan/snake) on your own
devices. Each app is a thin layer over one shared routing core (the
`snaked` helper, kept in its own repository); this repository holds the
per-platform apps.

| Platform | Folder | State |
| --- | --- | --- |
| Mac (macOS 26 or later) | `mac/` | first version: policies, tunnels, router (connected mode), activity, helper install |
| iPhone | | waits for a paid Apple developer account (Network Extension) |
| Android, Windows, Linux | | not started |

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
