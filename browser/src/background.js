// Tells Snake what pages load, once the person has switched that on
// (share.js). Private windows are left out, whatever the browser allows.

import { Collector, siteOf } from "./collect.js";
import { ask, hangUp, safari } from "./link.js";
import { NEEDED, shares } from "./share.js";

const browser = globalThis.browser ?? globalThis.chrome;

const every = 1000; // between two reports
const idle = 20000; // the way to Snake is closed after that: it keeps a program running
const rest = 60000; // after Snake could not be reached

const collected = new Collector();
let on = shares();
let timer;
let closing;
let restsUntil = 0;
let refused = 0; // reports in a row

// Tabs: { page, shut } by id, shut for private ones. The browser ends this
// script when nothing happens, and then it starts without them.
const tabs = new Map();
const begun = new Map(); // when requests began, by id

function tab(id) {
  let t = tabs.get(id);
  if (!t) {
    t = browser.tabs.get(id).then((t) => ({ page: siteOf(t.url), shut: t.incognito }), () => ({ page: "", shut: true }));
    tabs.set(id, t);
  }
  return t;
}

async function note(d) {
  const start = begun.get(d.requestId) ?? d.timeStamp;
  begun.delete(d.requestId);
  if (d.tabId < 0 || d.incognito) return;
  const { pages, full } = await on;
  if (!pages) return;
  const t = await tab(d.tabId);
  if (t.shut) return;
  if (d.fromCache) return;
  // A download leaves the tab on the page it has (onUpdated below).
  keep({ page: d.type === "main_frame" ? siteOf(d.url) : t.page, url: d.url, ip: d.ip, error: d.error, kind: d.type, method: d.method, status: d.statusCode, time: start, took: d.timeStamp - start }, full);
}

function keep(request, full) {
  if (Date.now() < restsUntil) return;
  collected.add(request, full);
  if (!collected.empty) timer ??= setTimeout(report, every);
}

/// One report, at most every second.
async function report() {
  try {
    const { pages, full } = await on;
    if (pages) {
      // Addresses leave the browser only while live traffic is open, and only
      // Snake knows that: it is asked each time, before they are sent.
      const { live = false } = await ask({ do: "report", full, pages: collected.takePages() });
      refused = 0;
      const still = await on; // the switches can have gone off meanwhile
      const requests = collected.takeRequests();
      if (live && still.pages && still.full && requests.length) await ask({ do: "report", full: true, requests });
      else collected.requests = [];
      if (!still.pages) collected.clear();
    } else collected.clear();
  } catch (e) {
    collected.clear();
    // One report that Snake does not take is no reason to stop. An older
    // Snake takes none.
    if (e.code !== "refused" || ++refused > 2) restsUntil = Date.now() + rest;
  }
  timer = collected.empty ? undefined : setTimeout(report, every);
  clearTimeout(closing);
  closing = setTimeout(hangUp, idle);
}

// Safari: seen.js in the page tells what it loaded.
function seen(message, sender) {
  if (sender.id !== browser.runtime.id || !Array.isArray(message?.seen) || !sender.tab || sender.tab.incognito) return;
  on.then(({ pages, full }) => {
    if (!pages) return;
    const page = siteOf(sender.tab.url ?? sender.url);
    for (const { url, kind, status, time, took } of message.seen) keep({ page, url, kind, status, time, took }, full);
  });
}

// One after another: two quick switches would cross.
let reading = Promise.resolve();
const readPages = () => (reading = reading.then(register).catch(() => {}));

async function register() {
  const { pages } = await on;
  const known = await browser.scripting.getRegisteredContentScripts({ ids: ["seen"] });
  if (pages && !known.length) await browser.scripting.registerContentScripts([{ id: "seen", js: ["seen.js"], matches: ["<all_urls>"], allFrames: true, runAt: "document_start" }]);
  if (!pages && known.length) await browser.scripting.unregisterContentScripts({ ids: ["seen"] });
}

let listening = false;

// Again after the browser allowed it: before, there is no webRequest.
function listen() {
  if (safari) return void readPages();
  if (listening || !browser.webRequest) return;
  listening = true;
  const all = { urls: ["<all_urls>"] };
  browser.webRequest.onBeforeRequest.addListener((d) => {
    if (begun.size > 5000) begun.clear();
    if (d.tabId >= 0 && !begun.has(d.requestId)) begun.set(d.requestId, d.timeStamp);
  }, all);
  browser.webRequest.onResponseStarted.addListener(note, all);
  browser.webRequest.onErrorOccurred.addListener(note, all);
}

function changed() {
  on = shares();
  on.then(({ pages, full }) => {
    if (!pages) collected.clear();
    if (!full) collected.requests = [];
  });
  listen();
}

listen();
browser.runtime.onInstalled.addListener(changed);
browser.runtime.onStartup.addListener(changed);
browser.storage.onChanged.addListener(changed);
browser.permissions.onAdded.addListener(async () => {
  changed();
  // Where a running script does not get what was just allowed, a new one does.
  await new Promise((done) => setTimeout(done, 1000));
  listen();
  if (!safari && !browser.webRequest && (await browser.permissions.contains(NEEDED))) browser.runtime.reload();
});
browser.permissions.onRemoved.addListener(changed);
// The page a tab shows. Back, or a page that was kept, may make no request.
browser.tabs.onUpdated.addListener((id, { url }) => url && tabs.delete(id));
browser.tabs.onRemoved.addListener((id) => tabs.delete(id));
if (safari) browser.runtime.onMessage.addListener(seen);
