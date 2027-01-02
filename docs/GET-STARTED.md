# Get started

## 1. Install

### Mac

1. Open `Snake.dmg` and drag Snake into Applications.
2. Open Snake, then **Diagnostics > Helper > Install Helper…**. macOS asks for an
   administrator password. The helper is the part that routes. It starts with the
   Mac, and only your account can control it.

Snake updates itself: it looks once a day, and puts the new version in place when it
restarts or quits.

### Windows

1. Unpack `Snake-windows-x64.zip` into a folder that can stay, and start `Snake.exe`.
2. Install the helper on the **Helper** page. Windows asks for an administrator once.

The app is not signed. Windows may warn before the first start, and blocks it where
Smart App Control is on.

While it is open, Snake looks for a newer version once a day and shows it on the
Overview. **Update** downloads it, checks that it comes from the same developer, and
opens the new version. When the helper changed too, press **Update helper** on the Helper
page. Version 0.10.0 and older cannot do this: to replace one, quit Snake and replace the folder.

### Android

Open `Snake.apk` on the phone. Android asks once whether your browser may install
apps. When you switch Snake on, it asks whether Snake may be the VPN. 
While the app is open, it looks for a newer version once a day and shows it on the
Overview. **Update** downloads and installs it. Android asks once whether Snake may
install apps. Snake closes for that, and routing comes back on by itself. Version
0.10.0 and older need the new APK by hand once, which installs over the old one.

### iPhone and iPad

The app is on TestFlight for the project's own testers. When you switch Snake on for
the first time, iOS asks to allow a VPN configuration.

## 2. Add a way out

Your ways out are on two pages:

| You have | Do this |
|---|---|
| A file from a VPN service or server | **Exits**: import it. WireGuard (`.conf`) and OpenVPN (`.ovpn`) work |
| A Snakey server | **Exits**: pair with it. The server shows icons, and you enter them here |
| A Snakey invite (`snakey-invite:…`) | **Exits**: paste it. On Windows this is under pairing, "Other ways" |
| A Snake router | **Devices**: save the router on its own network |

An **exit** is a way out that policies share: one or more tunnels, or a router. It
also holds the kill switch, which blocks traffic while no tunnel works, and the leak
protection.

## 3. Make a policy

On **Policies**, make a new one:

1. Give it a name and choose its exit.
2. Write what it takes under **Rules**, one rule on each line:

   ```
   netflix.com          # this site, with everything below it
   asn:2906             # all addresses of a network
   ```

3. Save. It works at once.

Policies are asked from top to bottom, and the first that fits wins. What no policy
takes goes out directly. The editor colors the rules, marks mistakes and suggests how
to go on. All rules are in
[RULES.md](https://github.com/irisariuan/snake-core/blob/main/RULES.md). There is also a
[version 2 of the language](FEATURES.md#rules-in-version-2), with conditions and variables.

## 4. See whether it works

- **Activity** shows each connection, and which policy it followed. You can make a
  rule out of what you see there.
- **Test a Connection**, on Policies, shows where a connection would go.
- **Diagnostics** looks names up and shows the log.

## If something is wrong

| What you see | What to do |
|---|---|
| A site ignores its policy | Look at the connection in Activity. If it has no name, the app uses its own encrypted DNS: switch on **Recognise Sites by Server Name** in the [default settings](FEATURES.md#where-the-settings-are) |
| Nothing works while the tunnel is down | The exit's kill switch does that on purpose |
| You need the normal internet for a moment | **Pause**, on the Overview. Everything goes out directly then, kill switches too |
| Android: another VPN stops Snake | Android runs one VPN app at a time |
| A rule for an app does nothing on an iPhone | iOS does not tell which app asks, so a policy with such a rule does nothing there. See [What works where](FEATURES.md#what-works-where) |
