import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

globalThis.location = { protocol: "chrome-extension:" };
const { siteOf } = await import("../src/link.js");
const { fileOf, said, tr, use } = await import("../src/words.js");

test("the site of an address", () => {
  for (const [address, site] of [
    ["https://www.example.com:8443/a?b", "www.example.com"],
    ["http://[2001:db8::1]/", "[2001:db8::1]"],
    ["https://b\u00fccher.example/", "xn--bcher-kva.example"],
    ["chrome://settings/", ""], ["about:blank", ""], ["file:///home/a", ""], ["data:text/html,x", ""], [undefined, ""], ["x", ""],
  ]) assert.equal(siteOf(address), site);
});

test("the language's file", () => {
  for (const [l, f] of [["en-US", ""], ["ja", "ja"], ["ja-JP", "ja"], ["ko", "ko"], ["kok", ""], ["zh-CN", "zh-Hans"], ["zh", "zh-Hans"], ["zh-TW", "zh-Hant"], ["zh-Hant-HK", "zh-Hant"], ["zh_TW", "zh-Hant"]]) {
    assert.equal(fileOf(l.replace("_", "-")), f, l);
  }
});

test("the helper's texts, not the names in them", () => {
  use({ app: { "Added to {0}.": "+{0}" }, core: { "Connected to tunnel \u201c{0}\u201d": "T\u201c{0}\u201d", "Blocked: {0}": "B {0}", "{0}: {1}": "{0}/{1}", Blocked: "B", "no tunnel is up": "none" } });
  assert.equal(said("Blocked: no tunnel is up"), "B none");
  assert.equal(said("Connected to tunnel \u201cBlocked\u201d"), "T\u201cBlocked\u201d");
  assert.equal(said("a: b"), "a: b");
  assert.equal(tr("Added to {0}.", "{1}$&"), "+{1}$&");
});

test("every language reads the ways", () => {
  for (const l of ["zh-Hans", "zh-Hant", "ja", "ko"]) {
    use(JSON.parse(readFileSync(new URL("../src/phrases/" + l + ".json", import.meta.url))));
    for (const text of ["Blocked: no tunnel is up", "Connected to tunnel \u201cx\u201d", "Not tunnelled", "Connecting to tunnel \u201cx\u201d"]) assert.notEqual(said(text), text, l);
  }
});
