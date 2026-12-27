// The words in the reader's language, as in the apps (SnakeKit's
// Localized.swift): the code holds the English text, i18n/phrases.py
// collects it and writes phrases/*.json.

let app = {};
let core = {};
let patterns = [];

/// The language's file, "" for English.
export function fileOf(language) {
  const l = language.toLowerCase();
  if (l.startsWith("zh")) return /hant|-tw|-hk|-mo/.test(l) ? "zh-Hant" : "zh-Hans";
  return ["ja", "ko"].find((x) => l === x || l.startsWith(x + "-")) ?? "";
}

export async function load(language, read) {
  const file = fileOf(language);
  if (file) use(await read("phrases/" + file + ".json"));
}

export function use(book) {
  app = book.app;
  core = book.core;
  // The most telling first.
  patterns = Object.entries(core)
    .map(([key, text]) => ({ parts: key.split(/\{\d+\}/), text }))
    .filter((p) => p.parts.length > 1)
    .sort((a, b) => b.parts.join("").length - a.parts.join("").length);
}

const fill = (text, values) => text.replace(/\{(\d+)\}/g, (all, n) => values[n] ?? all);

/// The extension's own text; {0}, {1}… are the values.
export const tr = (text, ...values) => fill(app[text] ?? text, values);

/// The values that make the parts this text, or null.
function match(text, parts) {
  const first = parts[0];
  const last = parts[parts.length - 1];
  if (!text.startsWith(first) || !text.endsWith(last) || text.length <= first.length + last.length) return null;
  let rest = text.slice(first.length, text.length - last.length);
  const values = [];
  for (const part of parts.slice(1, -1)) {
    const at = rest.indexOf(part, 1);
    if (at < 0) return null;
    values.push(rest.slice(0, at));
    rest = rest.slice(at + part.length);
  }
  return rest ? [...values, rest] : null;
}

/// The helper's text, which arrives in English. A reason inside it is
/// looked up too, but not what stands in quotes: a name somebody gave.
export function said(text, depth = 0) {
  if (core[text]) return core[text];
  if (depth > 3) return text;
  for (const p of patterns) {
    const values = match(text, p.parts);
    if (!values) continue;
    const words = values.map((v, i) => (p.parts[i].endsWith("“") && p.parts[i + 1].startsWith("”") ? v : said(v, depth + 1)));
    // "{0}: {1}" fits any text with a colon.
    if (words.every((w, i) => w === values[i]) && !/\p{L}/u.test(p.parts.join(""))) return text;
    return fill(p.text, words);
  }
  return text;
}
