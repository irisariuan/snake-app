# The browser extension

One extension for Chrome, Firefox (both on computers) and Safari (Mac,
iPhone, iPad). Its button shows how the site you are on goes through Snake,
adds the site to a policy, and pauses Snake.

Without more it looks at a tab only when its button is pressed (`activeTab`),
and at the page's other servers only when asked to.

## What it can tell Snake about pages

Two switches in the popup, both off at first. The first one has the browser
ask for access to all sites, and gives it back when it goes off. They are
shown only where the Snake App knows them, or while one is on.

| Switch | Tells | Chrome, Firefox | Safari |
|---|---|---|---|
| Sites and their servers | per page: the servers' names, how often each was asked | yes | yes, for the sites Safari was allowed on |
| | the address the browser found a server at, and what failed | yes | no |
| Full requests | address, method, kind, result and time of each request, only while live traffic is on in the Snake App | yes | no method and no failures |

- Private windows are always left out. Cached answers and requests that the
  browser or an ad blocker stopped are too.
- `background.js` sends a report about once a second (`do: "report"` of the
  same call). Snake's answer says whether live traffic is on. While it is off,
  no full address leaves the browser.
- Snake keeps it in memory, shows it in Activity, and decides nothing by it:
  tabs share connections, and a report can come after the connection.
- Safari has no `webRequest` for extensions like this one: `seen.js` in the
  page reads what the page loaded (Resource Timing).

## How it reaches Snake

Every message ends in one call of the helper, `POST /v1/browser`
(snake-core, `daemon/browser.go`). It gets the names of policies, tunnels and
routers and the rule for the site it asks about, but no keys and no activity.

| Browser | Way | Who allows it |
|---|---|---|
| Chrome, Firefox | the browser starts the `snake` program inside the app (snake-core, `internal/browserlink`) | the app's Settings, under Browser Extension: writes the file the browser looks for (`BrowserHosts` in `mac` and `windows`) |
| Safari on the Mac | `safari/SafariHandler.swift` inside the app, then a socket in the app group to the app (`BrowserLink.swift`) | Safari's own settings |
| Safari on iPhone and iPad | the same, to the tunnel extension while Snake is on | Settings > Apps > Safari > Extensions |

## Files

- `src/`: the extension itself, the same for all browsers. No build step
  changes the code. `src/phrases` and `src/_locales` are written by
  `python3 i18n/phrases.py`.
- `safari/`: the native half for Safari. The Xcode projects of `mac` and
  `ios` put it and `src/` into the target SnakeSafari.
- `test/`: `node --test browser/test/*.js`

## Try it

    python3 browser/build.py

- Chrome: `chrome://extensions`, Developer mode, Load unpacked:
  `browser/build/chrome`. `chrome-key.txt` gives it the id that the apps allow.
- Firefox 140 or later: `about:debugging`, This Firefox, Load Temporary
  Add-on: `browser/build/firefox/manifest.json`.

Then allow the browser in the Snake App.

## Publishing

`python3 browser/build.py --store` makes the files for the Chrome Web Store
and addons.mozilla.org. The Chrome store gives the extension an id of its own:
it must then be added to `BrowserHosts` on both platforms.
