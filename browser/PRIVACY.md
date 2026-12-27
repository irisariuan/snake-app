# Privacy of the Snake browser extension

Of 27 December 2026. It covers the extension for Chrome, Firefox and Safari.

**The extension sends nothing over the internet.** It talks only to the Snake App on the
same device. Its makers get no data from it: there is no server, no account, no statistics
and no advertising.

## What it reads, and when

| What | When | What for |
|---|---|---|
| The name of the open site, such as `example.com` | You press Snake's button | To show how the site goes, and to add it to a policy |
| The names of the servers the page loaded from | You open "Add other servers of this page too" | To let you add them to the policy too |
| The names of the sites you open and of the servers they use, the servers' addresses, and what fails | Only while "Sites and their servers" is on | To show them by page in Activity, in the Snake App |
| The full address, method, kind, result and time of each request | Only while "Full requests" is on too, and live traffic is on in the Snake App | To show them in live traffic |

Both switches are in the extension's window and are off at first. The first one makes the
browser ask you for access to all sites. Switch it off, and the extension gives that access
back.

It never reads what is on a page, what you type, passwords, cookies, or what a site sends
back. It leaves out private windows. A full address can hold private things, such as what
you searched for.

## Where it goes

- To the Snake App on the same device, and only if you allowed the browser there. The app keeps
  what the two switches tell it in memory. It does not write it to the disk and sends it
  to nobody.
- The browser itself keeps only how the two switches are set.
- A site that you add to a policy becomes a rule in Snake's settings. If you sync Snake's
  settings between your devices, the rule goes along.

Nothing is sold, shared, or used for anything else. The use of what the extension reads
complies with the
[Chrome Web Store User Data Policy](https://developer.chrome.com/docs/webstore/program-policies/policies),
including the Limited Use requirements.

## How to stop it

Switch both switches off, or remove the extension. **Clear** in Activity, or
restarting Snake, deletes what the app was told.

## Questions and changes

Ask in the [issues of this repository](https://github.com/irisariuan/snake-app/issues). They
are public, so leave private things out. A change of what the extension reads is written here
first, and the extension asks again before it reads more.
