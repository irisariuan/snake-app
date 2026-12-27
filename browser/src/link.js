// The way to Snake on this device. Chrome and Firefox start a small program
// of the Snake App for it, once the person has allowed the browser there.
// Safari hands messages to the extension inside the app.

const NAME = "com.ariuan.snake";
export const safari = location.protocol === "safari-web-extension:";
const browser = globalThis.browser ?? globalThis.chrome;

/// What Snake answered in place of a view. code: browser (this browser is
/// not allowed, or there is no Snake App), helper, off, old, refused.
export class Refusal extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

let port;
let last = 0;
const waiting = new Map();

function settle(answer) {
  const w = waiting.get(answer?.id);
  waiting.delete(answer?.id);
  if (!w) return;
  if (answer.view) w.done(answer.view);
  else w.failed(new Refusal(answer.code ?? "refused", answer.error ?? ""));
}

function open() {
  port = browser.runtime.connectNative(NAME);
  port.onMessage.addListener(settle);
  port.onDisconnect.addListener(() => {
    // Read, or Chrome reports it as an error nobody looked at.
    void browser.runtime.lastError;
    port = undefined;
    for (const w of waiting.values()) w.failed(new Refusal("browser", ""));
    waiting.clear();
  });
}

/// Asks Snake (BrowserAsk in snake-core's daemon/browser.go).
export function ask(what) {
  const id = ++last;
  return new Promise((done, failed) => {
    waiting.set(id, { done, failed });
    const lost = () => settle({ id, code: safari ? "helper" : "browser" });
    if (safari) {
      browser.runtime.sendNativeMessage(NAME, { id, ask: what }).then(settle, lost);
      return;
    }
    try {
      if (!port) open();
      port.postMessage({ id, ask: what });
    } catch {
      lost();
    }
  });
}

/// The page the person looks at: {tab, site}, site "" when it has none.
export async function page() {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  return { tab: tab?.id, site: siteOf(tab?.url) };
}

export function siteOf(address) {
  if (!address || !URL.canParse(address)) return "";
  const url = new URL(address);
  return url.protocol === "http:" || url.protocol === "https:" ? url.hostname : "";
}

/// The other servers that the page has loaded something from. They are read
/// from the page only when the person asks for them. own: the site, whose
/// names are left out.
export async function servers(tab, own) {
  const [found] = await browser.scripting.executeScript({
    target: { tabId: tab },
    func: () => performance.getEntriesByType("resource").map((e) => e.name),
  });
  const all = new Set((found?.result ?? []).map((address) => siteOf(address).replace(/^\[|\]$/g, "")));
  return [...all].filter((s) => s && s !== own && !s.endsWith("." + own)).sort();
}

export const reload = (tab) => browser.tabs.reload(tab);
export const language = () => browser.i18n.getUILanguage();
export const read = async (file) => (await fetch(browser.runtime.getURL(file))).json();
