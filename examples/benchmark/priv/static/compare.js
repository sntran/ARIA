// Clicks in the two pages, and measures the time until each one shows the change.
const form = document.querySelector("form");
const frames = [...document.querySelectorAll("iframe")];

// One click, until the text of the page is different.
function click({ contentDocument: page }) {
  const button = page.querySelector("main button");
  const start = performance.now();
  return new Promise((resolve) => {
    const observer = new MutationObserver(() => {
      observer.disconnect();
      resolve(performance.now() - start);
    });
    observer.observe(page, { subtree: true, childList: true, characterData: true });
    button.click();
  });
}

form.elements.page.addEventListener("change", ({ target }) => {
  for (const frame of frames) frame.src = `/${frame.dataset.library}/${target.value}`;
});

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const output = form.querySelector("output");
  const results = [];
  for (const frame of frames) {
    const times = [];
    for (let number = 0; number < 20; number++) times.push(await click(frame));
    const median = times.sort((one, two) => one - two)[10];
    results.push(`${frame.dataset.library === "aria" ? "ARIA" : "LiveView"}: ${median.toFixed(1)} ms`);
  }
  output.textContent = results.join(", ");
});
