// What pages load, gathered between two reports to Snake. No part of it is
// written down anywhere in the browser.

/// How the browser ended a request by itself, or an extension did: the page
/// was left, or an ad blocker is at work. The way there did not fail.
const OWN = /ERR_ABORTED|BINDING_ABORTED|ERROR_ABORT|BLOCKED_BY|CANCEL|CACHE/;

// Snake takes up to 256 KB at once, and 100 servers of a page.
const PAGES = 10;
const SERVERS = 300;
// Kept while Snake takes long to answer: pages, and servers of each.
const KEPT = 100;
const REQUESTS = 50;
const ADDRESS = 2000;
const NAME = 253; // no server has a longer one
const WORD = 100; // a page can make up a method of any length

/// The site of an address, "" for one that is of no server.
export function siteOf(address) {
  if (!address || !URL.canParse(address)) return "";
  const url = new URL(address);
  return /^(https?|wss?):$/.test(url.protocol) ? url.hostname : "";
}

export class Collector {
  pages = new Map();
  requests = [];

  get empty() {
    return !this.pages.size && !this.requests.length;
  }

  /// One answered or failed request of a page. full: with its address.
  add({ page, url, ip, error = "", kind = "", method = "", status = 0, time, took = 0 }, full) {
    const name = siteOf(url);
    if (!page || !name || page.length > NAME || name.length > NAME || OWN.test(error)) return;
    error = error.slice(0, WORD);
    let servers = this.pages.get(page);
    if (!servers && this.pages.size >= KEPT) return;
    if (!servers) this.pages.set(page, (servers = new Map()));
    if (!servers.has(name) && servers.size >= KEPT) return;
    const server = servers.get(name) ?? { name, count: 0 };
    server.count++;
    server.error = error;
    if (ip) server.ip = ip;
    servers.set(name, server);
    // The newest: a page that loads thousands a second is no use one by one.
    if (!full || url.length > ADDRESS) return;
    this.requests.push({ time: Math.round(time), took: Math.round(took), method: method.slice(0, WORD), url: url.replace(/^ws/, "http").replace(/#.*/s, ""), kind: kind.slice(0, WORD), page, status, error });
    if (this.requests.length > REQUESTS * 4) this.requests.shift();
  }

  /// Takes out the pages that fit in one report.
  takePages() {
    const pages = [];
    let room = SERVERS;
    for (const [page, servers] of this.pages) {
      if (pages.length === PAGES || !room) break;
      const some = [...servers.values()].slice(0, room);
      room -= some.length;
      pages.push({ page, servers: some });
      for (const s of some) servers.delete(s.name);
      if (!servers.size) this.pages.delete(page);
    }
    return pages;
  }

  takeRequests() {
    return this.requests.splice(0, REQUESTS);
  }

  clear() {
    this.pages.clear();
    this.requests = [];
  }
}
