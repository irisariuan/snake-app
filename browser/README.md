# The browser extension

One extension for Chrome, Firefox (both on computers) and Safari (Mac,
iPhone, iPad). Its button shows how the site you are on goes through Snake,
adds the site to a policy, and pauses Snake.

Without more it looks at a tab only when its button is pressed (`activeTab`),
and at the page's other servers only when asked to.

## Install

Safari's comes with the Snake App. For the others, take the newest `browser-`
[release](https://github.com/irisariuan/snake-app/releases):

- **Firefox** 140 or later: open `Snake-for-Firefox.xpi`. If the release has only
  `Snake-for-Firefox-unsigned.zip`, unpack it and load `manifest.json` as under
  [Try it](#try-it). Firefox then forgets it when it closes.
- **Chrome:** unpack `Snake-for-Chrome.zip` into a folder that stays. In
  `chrome://extensions`, switch on Developer mode, press Load unpacked and choose
  the folder.

Then allow the browser in the Snake App, under Browser Extension.

## What it can tell Snake about pages

**Not released yet** in the apps: it came after their version 0.4.0. What the extension
reads, in words for the people who use it: [PRIVACY.md](PRIVACY.md), which is also the
privacy policy in the Chrome Web Store.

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
- `test/`: `node --test browser/test/*.js` and `python3 browser/test/sign_test.py`

## Try it

    python3 browser/build.py

- Chrome: `chrome://extensions`, Developer mode, Load unpacked:
  `browser/build/chrome`. `chrome-key.txt` gives it the id that the apps allow.
- Firefox 140 or later: `about:debugging`, This Firefox, Load Temporary
  Add-on: `browser/build/firefox/manifest.json`.

Then allow the browser in the Snake App.

## Publishing

The workflow `browser-extension`, run by hand on main, packs both and puts
them in a `browser-` release. Their version is that of the apps and the
number of the run (`0.4.0.7`).

- **Firefox** keeps only what Mozilla signed. The workflow has that done when
  the environment `testflight` holds `AMO_KEY` and `AMO_SECRET` (the two parts
  of an API key from addons.mozilla.org), and sends nothing to Mozilla
  otherwise. It is signed as "unlisted": not shown on addons.mozilla.org
  (`sign.py`). An installed copy looks for a newer one in the file
  `updates.json` of the release `firefox-updates`, so that release stays.
- **Chrome** installs only from the Chrome Web Store, or unpacked in Developer
  mode. `python3 browser/build.py --store --version 0.5.0.7` makes the store's
  file, uploaded by hand with a higher version each time. The store gave the
  extension an id of its own; `BrowserHosts` allows both, in the apps after
  version 0.4.0.

The extension can be newer than the Snake App. What an older helper does not
know must stay hidden or be harmless (`pages` in `BrowserView`).
