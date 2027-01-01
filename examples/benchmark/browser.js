// Measures the two libraries in Chromium, through the slow network of the example, and adds
// the results to `results.json`. Start the server first: `MIX_ENV=prod mix run --no-halt`.
//
//     npm install --no-save playwright && npx playwright install chromium && node browser.js

const { readFileSync, writeFileSync } = require("node:fs");
const { chromium } = require("playwright");

const port = Number(process.env.PORT ?? 4000) + 1;
const median = (values) => values.sort((one, two) => one - two)[values.length >> 1];

// The time when the page is live: the first event of the stream, or the class of LiveView.
function watch() {
  globalThis.live = new Promise((resolve) => {
    const { EventSource } = globalThis;
    globalThis.EventSource = class extends EventSource {
      constructor(...options) {
        super(...options);
        this.addEventListener("page", () => resolve(performance.now()), { once: true });
      }
    };
    const look = () => {
      if (document.querySelector(".phx-connected")) resolve(performance.now());
      else requestAnimationFrame(look);
    };
    look();
  });
}

// The time from a click until the page shows the change.
function click() {
  const start = performance.now();
  return new Promise((resolve) => {
    new MutationObserver((_changes, observer) => {
      observer.disconnect();
      resolve(performance.now() - start);
    }).observe(document, { subtree: true, childList: true, characterData: true });
    document.querySelector("main button").click();
  });
}

(async () => {
  const browser = await chromium.launch();
  const results = {};
  for (const library of ["aria", "live_view"]) {
    const rounds = [];
    for (let round = 0; round < 5; round++) {
      // A new context has an empty cache.
      const context = await browser.newContext();
      await context.addInitScript(watch);
      const page = await context.newPage();
      await page.goto(`http://localhost:${port}/${library}/counter`);
      const live = await page.evaluate(() => globalThis.live);
      const clicks = [];
      for (let number = 0; number < 10; number++) clicks.push(await page.evaluate(click));
      rounds.push({ live, click: median(clicks) });
      await context.close();
    }
    results[library] = {};
    for (const key of ["live", "click"]) {
      results[library][key] = median(rounds.map((round) => round[key]));
    }
  }
  await browser.close();
  const file = `${__dirname}/results.json`;
  const all = { ...JSON.parse(readFileSync(file)), browser: results };
  writeFileSync(file, JSON.stringify(all));
  console.log(results);
})();
