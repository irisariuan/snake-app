# Release the apps

All releases are started by hand: **Actions > the workflow > Run workflow**, on `main`.

| App | Workflow | Where it goes |
|---|---|---|
| Mac | `mac-dmg` | a release `mac-DATE`, with `Snake.dmg` |
| Windows | `windows-zip` | a release `windows-DATE`, with `Snake-windows-x64.zip` |
| Android | `android-apk` | a release `android-DATE`, with `Snake.apk` |
| iPhone | `testflight` | TestFlight |
| Browser extension for Chrome and Firefox | `browser-extension` | a release `browser-DATE`. [How it is signed](../browser/README.md#publishing) |

They can run side by side.

## Before you start

1. **The version.** The four apps share one number, in the file `VERSION`.
   - Something new: a new number. `sh scripts/version.sh 0.5.0` writes it into every app.
     Merge that first.
   - Only fixes: keep the number. Each build gets a new build number by itself.
2. **The Mac and iPhone go together** when the format of the iCloud sync changed. An older
   app stops syncing then.
3. **The documents.** Something new is released now: take its "not released yet" marks out.
   `grep -rniE 'not released yet|next release' --include='*.md' .` finds them.
4. **The core.** The workflows take the newest `main` of snake-core. The field `core`
   takes another branch, tag or commit.

The Safari extension is inside the Mac and iPhone apps.

To try a build without publishing it, switch off **Publish** (iPhone: **Send**).
`mac-dmg` can also build an older commit of `main`, so that the Mac app matches an iPhone
app that was already sent.

## How they are signed

| App | Signed with | Without it |
|---|---|---|
| Mac | the team's Developer ID certificate, and checked by Apple | macOS would stop the download |
| iPhone | by Apple, in the cloud | |
| Android | the project's own key | An update installs only with the same key. **If it is lost, everybody must remove the app and install it again** |
| Windows | not signed for Windows. The zip has a signature of its own, for the app's updater | Windows warns, and Smart App Control blocks it. **If the updater's key is lost, everybody must download the next version by hand** |

The keys are in the repository's environment `testflight`, which only `main` may use. The
first lines of each workflow say which secrets it needs. Building and signing are separate
jobs, so that nothing downloaded runs next to a key.

This repository is public, and so are its logs. No step may print an account, a team or a
certificate.

## Who gets it

- **Mac:** the app looks once a day for a release that starts with `mac-`, and updates
  itself.
- **Android:** the app looks once a day, while it is open, for a release that starts with
  `android-`, and installs it when the person presses **Update**. Android takes only an
  APK with the same key.
- **Windows:** the same, for a release that starts with `windows-` and has a signature
  (`Snake-windows-x64.zip.sig`). The app replaces its own folder and opens again. Older
  versions than that are replaced by hand.
- **iPhone:** TestFlight updates it, for internal testers only.
  [More on TestFlight](../ios/README.md#testflight).
