// Safari only: tells the extension what this page has loaded. It is in a page
// only while the person lets the extension tell Snake about pages.
(() => {
  const browser = globalThis.browser ?? globalThis.chrome;
  if (browser.extension?.inIncognitoContext) return;
  let found = [];
  let timer;
  const tell = () => {
    timer = undefined;
    const seen = found;
    found = [];
    browser.runtime.sendMessage({ seen }).catch(() => watch.disconnect());
  };
  const watch = new PerformanceObserver((list) => {
    for (const e of list.getEntries()) {
      found.push({ url: e.name, kind: e.entryType === "navigation" ? "main_frame" : e.initiatorType, status: e.responseStatus ?? 0, time: performance.timeOrigin + e.startTime, took: e.duration });
    }
    if (found.length > 1000) found = found.slice(-1000);
    timer ??= setTimeout(tell, 1000);
  });
  for (const type of ["navigation", "resource"]) watch.observe({ type, buffered: true });
})();
