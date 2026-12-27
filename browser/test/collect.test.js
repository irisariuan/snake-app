import assert from "node:assert/strict";
import { test } from "node:test";
import { Collector, siteOf } from "../src/collect.js";

test("the site of an address", () => {
  for (const [address, site] of [
    ["https://www.example.com:8443/a?b", "www.example.com"], ["wss://a.example/", "a.example"],
    ["http://[2001:db8::1]/", "[2001:db8::1]"],
    ["https://b\u00fccher.example/", "xn--bcher-kva.example"],
    ["chrome://settings/", ""], ["about:blank", ""], ["file:///home/a", ""], ["data:text/html,x", ""], [undefined, ""], ["x", ""],
  ]) assert.equal(siteOf(address), site);
});

test("names only, unless full requests are on", () => {
  const c = new Collector();
  const secret = "https://cdn.example/secret?token=1#here";
  c.add({ page: "a.example", url: secret, ip: "203.0.113.1", time: 5 }, false);
  c.add({ page: "a.example", url: "https://cdn.example/2", error: "net::ERR_CONNECTION_RESET", time: 6 }, false);
  c.add({ page: "a.example", url: "https://ads.example/", error: "net::ERR_BLOCKED_BY_CLIENT", time: 6 }, false);
  c.add({ page: "a.example", url: "https://left.example/", error: "NS_BINDING_ABORTED", time: 6 }, false);
  c.add({ page: "", url: secret, time: 6 }, true);
  const pages = c.takePages();
  const requests = c.takeRequests();
  assert.deepEqual(pages, [{ page: "a.example", servers: [{ name: "cdn.example", count: 2, error: "net::ERR_CONNECTION_RESET", ip: "203.0.113.1" }] }]);
  assert.deepEqual(requests, []);
  assert.ok(c.empty);
  c.add({ page: "a.example", url: secret, method: "GET", kind: "script", status: 200, time: 5.4, took: 2.6 }, true);
  assert.deepEqual(c.takeRequests(), [{ time: 5, took: 3, method: "GET", url: "https://cdn.example/secret?token=1", kind: "script", page: "a.example", status: 200, error: "" }]);
});

test("a report has a size, and nothing is lost", () => {
  const c = new Collector();
  for (let p = 0; p < 12; p++) for (let s = 0; s < 50; s++) c.add({ page: `p${p}.example`, url: `https://s${s}.example/${"x".repeat(1900)}`, time: 1 }, true);
  let servers = 0;
  let sent = 0;
  while (!c.empty) {
    const pages = c.takePages();
    const requests = c.takeRequests();
    for (const part of [pages, requests]) assert.ok(JSON.stringify(part).length < 1 << 18);
    servers += pages.flatMap((p) => p.servers).length;
    sent += requests.length;
  }
  assert.equal(servers, 600);
  assert.equal(sent, 200);
});

test("a page cannot fill the memory, and a broken way is no choice of the browser", () => {
  const c = new Collector();
  for (let i = 0; i < 1000; i++) c.add({ page: `p${i}.example`, url: "https://a.example/", time: 1 }, false);
  for (let i = 0; i < 1000; i++) c.add({ page: "p0.example", url: `https://s${i}.example/`, method: "M".repeat(1e5), time: 1 }, true);
  assert.equal(c.pages.size, 100);
  assert.equal(c.pages.get("p0.example").size, 100);
  assert.ok(c.requests.every((r) => r.method.length === 100));
  c.clear();
  c.add({ page: "a.example", url: `https://${"a".repeat(1e5)}.example/`, time: 1 }, true);
  c.add({ page: "a".repeat(1e5), url: "https://a.example/", time: 1 }, true);
  assert.ok(c.empty);
  c.add({ page: "a.example", url: "https://a.example/", error: "net::ERR_ABORTED", time: 1 }, false);
  assert.ok(c.empty);
  c.add({ page: "a.example", url: "https://a.example/", error: "net::ERR_CONNECTION_ABORTED", time: 1 }, false);
  assert.equal(c.takePages()[0].servers[0].error, "net::ERR_CONNECTION_ABORTED");
});
