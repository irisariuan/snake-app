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
back. Safari asks site by site, and tells the extension neither the servers' addresses nor
what fails; you can take the access back in Safari's settings.

To find the names, the extension is handed full addresses by the browser and keeps only the
name. With "Full requests" on it also holds the addresses, normally for about a second, until
Snake says whether live traffic is on. If it is off, they are thrown away and never leave the
browser.

It never reads what is on a page, what you type, passwords, cookies, or what a site sends
back. The two switches never cover private windows. If you allow the extension in private
windows yourself, its button works there too, and a site you add there is saved as a rule. A full address can hold private things, such as what
you searched for.

## Where it goes

- To the Snake App on the same device, and only if you allowed it: in the Snake App for
  Chrome and Firefox, in Safari's settings for Safari. The app keeps what the two switches
  tell it in memory. It does not write it to the disk or send it to anyone by itself. It is
  in a file only if you save live traffic as one (**Save as HAR**).
- If you use scripts of your own in Snake's rules (`extension:`), they are asked about site
  names too, and can do with them what you allowed them.
- The browser itself keeps only how the two switches are set.
- A site that you add to a policy becomes a rule in Snake's settings. If you sync Snake's
  settings between your devices, the rule goes along. A computer that you let manage this
  one sees it too.

Nothing is sold, shared, or used for anything else. The use of what the extension reads
complies with the
[Chrome Web Store User Data Policy](https://developer.chrome.com/docs/webstore/program-policies/policies),
including the Limited Use requirements.

## How to stop it

Switch both switches off, or remove the extension. In Activity, **Clear** in the list of pages
deletes the pages, and **Clear** under Live Traffic deletes the requests. Switching Snake off
or restarting it deletes both. Rules you added stay until you delete them.

## Questions and changes

Ask in the [issues of this repository](https://github.com/irisariuan/snake-app/issues). They
are public, so leave private things out. A change of what the extension reads is written here
first, and the extension asks again before it reads more.
