# HTTPS interception

Normally nobody between an app and a site can read an HTTPS connection, and neither can
Snake. When you switch interception on, Snake opens the connections to **the sites you
list**. You can then watch them, block parts, and change what is inside.

```
 app ◀── secured with Snake's own certificate ──▶ Snake ◀── secured with the site's ──▶ site
                                                   │
                                            your MITM rules
```

It is off until you switch it on, and it can only be switched on at the device itself.

## Set it up

1. Switch on **Intercept HTTPS** in the [settings](FEATURES.md#where-the-settings-are).
   Snake makes a certificate authority. Its key never leaves the device.
2. Trust that certificate. The settings say how on your system.
3. Open the policy that takes the site, and list the site in its **MITM** tab, one on each
   line. A policy counts only for its own connections. For sites that no policy takes, use a
   policy without any rules.
4. Open **Activity**. The requests to these sites appear, with their address, app and result.
   Switch live traffic on there to see the headers and bodies too.

**Trust the certificate only on a device of your own**, and stop trusting it when you no
longer need it. Whoever has its key could pretend to be any site to this device.

## What you can do

| I want to | Rule in the MITM tab |
|---|---|
| See a site's traffic | `example.com` |
| See the traffic of two sites | `(a.com\|b.com)` |
| See every site that the policy's other rules name | `*` |
| See every site there is | `**` |
| Never open a site | `!bank.example` |
| Block requests | `drop:example.com/ads` |
| Block requests with any name in the middle of the path | `drop:example.com/users/*/ads` |
| Change a text in a page | `replace:example.com;text:old;to:new` |
| Change a field in JSON | `replace:example.com/api;field:user.name;to:Bob` |
| Change a field in Protobuf or gRPC, by its number | `replace:example.com/api;field:1.2;to:Bob` |
| Change a header | `header:example.com;set:"User-Agent: Test"` |
| Answer in the site's place | `fake:example.com/api;body:'{"ok":true}'` |
| Ask for another path | `rewrite:example.com/v1;to:/v2` |
| Make a site slow | `slow[delay=2s;speed=50KB]:example.com/video` |
| Decide with a script | `extension:example.com;run:my-script` |
| Change WebSocket messages with a script | `extension[part=message]:example.com;run:my-script` |

In a path, `*` is any text up to the next `/`, and `**` is any text. At
the end of a path both are any text. Behind a command, `*` is every site that other lines
open: `drop:*/ads`. `drop:**/ads` opens every site there is.

`*` alone on a line meant every site before. Snake writes such a line as `**` once, when you
update, so your saved rules do the same as before. A device with an older Snake stops syncing
when a rule uses the new `*`, or `**` behind a command, until you update it there.

Every command and option is in
[RULES.md, MITM rules](https://github.com/irisariuan/snake-core/blob/main/RULES.md#mitm-rules).
There are forms for the common ones, so you do not have to know the words.

**A rule from what you see:** open a request in Activity and choose **New Rule…**. Snake
writes the rule and shows what it would have done with that request. **Test on a
Request…** in the MITM tab does the same with all rules of the tab. Nothing is sent for
such a test.

**What was changed** stands above the contents of a request: red with − is what came,
green with + is what was passed on.

**Change a request or an answer by hand:** pause a site in Activity, or send a request
again. Protobuf and gRPC bodies can be changed too. Snake shows them as a text with the
numbers of the fields, such as `1: "Ann"`, and turns it back into bytes. A paused body that
it could not write back exactly goes as it is. Protobuf has no names in it, so `field:` in a
rule takes these numbers too: `1.2` is field 2 inside field 1.

`http://` pages of the same sites follow the same rules. They need no certificate.

## Rules from elsewhere

New MITM rules that somebody else can write wait for your yes. These are rules from your
other devices in iCloud, a new version of a rule list from its web address, and a
`redirect:` rule that a router you follow has changed. Rules such as `*` also wait when
another device gives their policy other sites, in the policy or in its rule lists.

The Policies page says what waits. On the Mac, iPhone and iPad, click or tap
that line to get to the place where you say yes. With several, choose one first.

**Accept Incoming MITM Rules** in the settings, under HTTPS Interception, uses them at once
instead. It is off at first and counts for one device only. Whoever can change those rules
can then have Snake read and change more of your traffic without asking you. These still
wait:

- What waited before.
- A `redirect:` rule from a device that manages this one, or from a router which that
  device had this one follow or whose policies it changed. Follow the router anew on this
  device to trust it again.
- The MITM rules of a followed policy, when the router uses its number for another policy.

## Where the requests stay

Snake notes the newest 200 requests in memory, also while Activity is closed. Their full
address can hold private codes. Switch **Capture in Background** off in the settings to have
them noted only while Activity is open, or another page that lists requests to pick from.
Those noted before are then removed, except where a rule did something or while live traffic
is on. Connections that were open before you opened Activity may show nothing until the app
connects again. **Clear** in Activity removes them too, and they are gone when Snake stops.

## Where the contents stay

The contents of requests can hold passwords, so they are kept only while live traffic is on.
Snake keeps the first 64 KB of each in memory.
If you choose more under **Keep of Each Body**, large ones go to files that other users and
apps cannot read. All of it is deleted when you clear the list, switch live traffic off, stop
Snake, or do not look at it for 10 minutes. They are never in the log. A device that manages
this one does not get to see them.

## Limits

- **Some apps accept only their own site's certificate.** Nobody can open those. Snake
  notices, leaves them alone for a while, and lists them. You can have it block them
  instead.
- **Sites that only work untouched:** with **Capture in Background** on, Snake reads the
  requests of every site you list all the time, also of those without a rule for contents. If
  a site breaks from that, switch it off or take the site off the list.
- **Android:** most apps accept only the authorities that came with Android, whatever you
  install.
- **Revoked certificates:** Snake checks a site's certificate against those that the
  system trusts. It does not look up whether it was revoked. A browser may do more.
- **iCloud Private Relay**, where it stays on, hides Safari's connections from Snake.
- **Rules in version 2 (Hiss):** a policy that uses them has its MITM tab in version 2 too
  ([its rules](https://github.com/irisariuan/snake-hiss/blob/main/LANGUAGE.md#mitm-rules)),
  and cannot use MITM rule lists.
- **[Version 2.1](FEATURES.md#version-21)** has no MITM tab: the
  rules stand in `@place mitm { }` among the policy's others.
- **iPhone:** a rule for one app (`app=`) does nothing there.
