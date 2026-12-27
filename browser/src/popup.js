import { ask, language, page, read, reload, safari, servers } from "./link.js";
import { share, shares } from "./share.js";
import { load, said, tr } from "./words.js";

const root = document.getElementById("page");

/// What is shown: the page, Snake's view of it, and what the person just did.
const now = { tab: undefined, site: "", view: undefined, refusal: undefined, done: undefined, problem: "", busy: false, found: undefined, picked: new Set(), open: false, shares: { pages: false, full: false } };

function el(name, props = {}, ...inside) {
  const e = Object.assign(document.createElement(name), props);
  e.append(...inside.filter((x) => x !== undefined && x !== ""));
  return e;
}

const button = (text, act) => el("button", { type: "button", textContent: text, disabled: now.busy, onclick: act });

// A shape for each way, so that colour never says it alone.
const SHAPES = {
  tunnel: "M5 11V8a5 5 0 0 1 10 0v3M4 11h12v7H4z",
  block: "M10 2.5a7.5 7.5 0 1 0 0 15 7.5 7.5 0 0 0 0-15zM5 5l10 10",
  direct: "M3 10h13M11 5l5 5-5 5",
  paused: "M7 4v12M13 4v12",
  connecting: "M10 2.5a7.5 7.5 0 1 0 0 15 7.5 7.5 0 0 0 0-15zM10 6v4l3 2",
};
SHAPES.router = SHAPES.server = SHAPES.tunnel;
SHAPES.off = SHAPES.paused;

function mark(state) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 20 20");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  for (const [k, v] of Object.entries({ d: SHAPES[state] ?? SHAPES.direct, fill: "none", stroke: "currentColor", "stroke-width": "1.8", "stroke-linecap": "round", "stroke-linejoin": "round" })) path.setAttribute(k, v);
  svg.append(path);
  return svg;
}

const state = (kind, text) => el("p", { className: "state " + kind }, mark(kind), el("span", { textContent: text }));

/// Asks Snake. What it will answer is shown at once, and taken back with
/// the reason when it fails.
async function act(what, guess) {
  const before = { view: now.view, done: now.done };
  Object.assign(now, { busy: true, problem: "" }, guess);
  draw();
  try {
    now.view = await ask({ site: now.site, ...what });
    now.refusal = undefined;
    return now.view;
  } catch (e) {
    Object.assign(now, before);
    if (e.code === "refused") now.problem = said(e.message) || tr("Snake did not answer.");
    else now.refusal = e.code ?? "helper";
  } finally {
    now.busy = false;
    draw();
  }
}

async function add(policy) {
  const more = [...now.picked];
  const site = now.view.site;
  const guess = { ...now.view, site: { ...site, state: policy.state, text: policy.text, policy: policy.name, rule: "", add: [] } };
  const view = await act({ do: "add", policy: policy.id, more }, { view: guess, done: { text: tr("Added to {0}.", policy.name) } });
  if (!view?.added) return;
  const { undo, left } = view.added;
  now.done = { text: tr("Added to {0}.", policy.name), undo, left: left ?? [] };
  now.picked.clear();
  now.open = false;
  draw();
}

function pauseText(paused) {
  if (!paused.until) return tr("Paused until resumed");
  return tr("Paused until {0}", new Date(paused.until).toLocaleTimeString(language(), { hour: "numeric", minute: "2-digit" }));
}

function pausing() {
  const { paused } = now.view;
  if (paused) {
    return el("section", { className: "notice" }, state("paused", pauseText(paused)),
      el("div", { className: "row" }, button(tr("Resume"), () => act({ do: "resume" }, { view: { ...now.view, paused: undefined } }))));
  }
  const pause = (minutes) => {
    const until = minutes ? new Date(Date.now() + minutes * 60000).toISOString() : undefined;
    return act({ do: "pause", minutes }, { view: { ...now.view, paused: { until } } });
  };
  return el("section", {}, el("h2", { textContent: tr("Pause Snake") }),
    el("div", { className: "row" }, button(tr("For 5 minutes"), () => pause(5)), button(tr("For 1 hour"), () => pause(60)), button(tr("Until I resume"), () => pause(0))));
}

function why(site) {
  if (!site.policy) return tr("No policy takes this site.");
  // What the helper calls a policy's whole app or all traffic is no rule.
  return /^(app|all)?$/.test(site.rule ?? "") ? tr("Policy: {0}", site.policy) : tr("Policy: {0}, rule: {1}", site.policy, site.rule);
}

function added() {
  const { text, undo, left = [] } = now.done;
  return el("section", { className: "notice" }, el("p", { textContent: text }),
    left.length ? el("p", { className: "soft", textContent: tr("Not added, as another policy or an exception decides about them: {0}", left.join(", ")) }) : undefined,
    el("p", { className: "soft", textContent: tr("Open connections keep their way. Reload the page to use the new one.") }),
    el("div", { className: "row" },
      button(tr("Reload Page"), () => reload(now.tab)),
      undo ? button(tr("Undo"), () => act({ do: "undo", undo }, { done: undefined })) : undefined));
}

function others() {
  const box = el("details", { open: now.open }, el("summary", { textContent: tr("Add other servers of this page too") }));
  const list = el("div", { className: "servers" });
  const show = () => {
    list.replaceChildren(...now.found.map((s) => {
      const check = el("input", { type: "checkbox", checked: now.picked.has(s), onchange: () => (check.checked ? now.picked.add(s) : now.picked.delete(s)) });
      return el("label", {}, check, s);
    }));
    if (!now.found.length) list.replaceWith(el("p", { className: "soft", textContent: tr("The page has loaded from no other server.") }));
  };
  box.append(el("p", { className: "soft", textContent: tr("Choose them, then the policy. Pages often need servers with other names, for pictures or videos.") }), list);
  box.ontoggle = async () => {
    now.open = box.open;
    if (!box.open || now.found) return;
    try {
      now.found = await servers(now.tab, now.view.site.adds);
    } catch {
      list.replaceWith(el("p", { className: "soft", textContent: tr("The browser does not let extensions look at this page.") }));
      return;
    }
    show();
  };
  if (now.found) show();
  return box;
}

const choice = (policy) => el("button", { type: "button", disabled: now.busy, onclick: () => add(policy) },
  el("div", { textContent: policy.name }), el("div", { className: "soft", textContent: said(policy.text) }));

function adding(site) {
  if (!site.add.length) return undefined;
  return el("section", {}, el("h2", { textContent: tr("Add {0} to", site.adds) }),
    el("div", { className: "list" }, ...site.add.map(choice)), others());
}

/// Switches what Snake is told. It shows at once, and goes back when the
/// browser or the person refuses.
async function choose(what) {
  const before = now.shares;
  now.shares = { ...before, ...what };
  if (!now.shares.pages) now.shares.full = false;
  const asked = share(what.pages === false ? { pages: false, full: false } : what); // before anything else (share.js)
  draw();
  if (!(await asked.catch(() => false))) now.shares = before;
  draw();
}

function toggle(name, title, text, disabled) {
  const box = el("input", { type: "checkbox", id: name, checked: now.shares[name], disabled, onchange: () => choose({ [name]: box.checked }) });
  box.setAttribute("role", "switch");
  box.setAttribute("aria-describedby", name + "-about");
  return el("div", { className: "switch" }, box, el("label", { htmlFor: name, textContent: title }), el("p", { className: "soft", id: name + "-about", textContent: text }));
}

function sharing() {
  return el("section", {}, el("h2", { textContent: tr("Tell Snake about pages") }),
    el("div", { className: "list" },
      toggle("pages", tr("Sites and their servers"), safari ? tr("Names of the sites you open and of the servers they use. Activity shows them by page.")
        : tr("Names of the sites you open, the servers they use, and what fails. Activity shows them by page.")),
      toggle("full", tr("Full requests"), tr("Full addresses too, but only while live traffic is on in the Snake App. They can hold private things."), !now.shares.pages)),
    el("p", { className: "soft", textContent: tr("Never from private windows. Snake keeps it in memory, on this device only.") }));
}

function sitePart() {
  const { site, paused } = now.view;
  if (!site) return el("section", {}, el("p", { className: "soft", textContent: tr("Open a website to see how it goes through Snake.") }));
  const how = paused ? state("paused", tr("Paused")) : state(site.state, said(site.text));
  return el("section", {}, el("h1", { textContent: site.name }), how, el("p", { className: "soft", textContent: why(site) }));
}

/// What is in the way when Snake cannot be asked.
function trouble() {
  switch (now.refusal) {
    case "browser": return [tr("Snake does not know this browser yet"), tr("Open the Snake App, go to Settings, and allow this browser under Browser Extension.")];
    case "off": return [tr("Snake is off"), tr("Nothing is routed or blocked until it is on again.")];
    case "old": return [tr("The Snake App is too old for this extension"), tr("Update the Snake App.")];
    default: return [tr("Snake is not running"), tr("Open the Snake App.")];
  }
}

function draw() {
  if (now.refusal) {
    const [title, text] = trouble();
    root.replaceChildren(el("section", { className: "notice" }, state("off", title), el("p", { className: "soft", textContent: text }),
      el("div", { className: "row" }, button(tr("Try Again"), () => act({ do: "site" })))),
      // What is on can always be switched off.
      ...(now.shares.pages ? [sharing()] : []));
    return;
  }
  if (!now.view) {
    if (now.problem) {
      root.replaceChildren(el("section", { className: "notice" }, el("p", { className: "block", role: "alert", textContent: now.problem }),
        el("div", { className: "row" }, button(tr("Try Again"), () => act({ do: "site" })))));
    }
    return;
  }
  const parts = [sitePart()];
  if (now.view.offline) parts.push(state("off", tr("This device has no network.")));
  if (now.problem) parts.push(el("p", { className: "block", role: "alert", textContent: now.problem }));
  if (now.done) parts.push(added());
  else if (now.view.site) parts.push(adding(now.view.site));
  // The extension updates on its own: this Snake can be older.
  parts.push(pausing(), now.view.pages || now.shares.pages ? sharing() : undefined);
  // The switch that has the keyboard keeps it.
  const focus = document.activeElement?.id;
  root.replaceChildren(...parts.filter(Boolean));
  if (focus) document.getElementById(focus)?.focus();
}

async function start() {
  await load(language(), read).catch(() => {});
  document.documentElement.lang = language();
  Object.assign(now, await page(), { shares: await shares() });
  await act({ do: "site" });
}

start();
