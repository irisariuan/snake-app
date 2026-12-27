// What the person lets the extension tell Snake. Both are off at first:
//   pages  the sites that are opened, the servers they use and what fails
//   full   full addresses too, which Snake takes only while live traffic is open

import { safari } from "./link.js";

const browser = globalThis.browser ?? globalThis.chrome;

/// What the browser must allow for it. Safari has no webRequest for
/// extensions like this one; there a script in the page reads what it loaded.
export const NEEDED = { permissions: safari ? [] : ["webRequest"], origins: ["<all_urls>"] };

/// The switches as they work: nothing is told that the browser does not allow.
export async function shares() {
  const { pages = false, full = false } = await browser.storage.local.get(["pages", "full"]);
  // Safari allows it site by site, and asks at each.
  const allowed = pages && (safari || (await browser.permissions.contains(NEEDED)));
  return { pages: allowed, full: allowed && full };
}

/// Switches it, and says whether that worked. The browser asks the person,
/// and wants to do so right at their click: nothing may be waited for before.
/// It can close the popup for that, so what they chose is saved first.
export async function share(what) {
  const saved = browser.storage.local.set(what);
  if (what.pages) {
    const yes = await browser.permissions.request(NEEDED).catch(() => false);
    await saved;
    if (!yes) await browser.storage.local.set({ pages: false, full: false });
    return yes;
  }
  await saved;
  if (what.pages === false) await browser.permissions.remove(NEEDED).catch(() => {});
  return true;
}
