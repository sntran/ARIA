// Islands: a custom element of the page gets its script only when the page has it. The
// import map of the page gives the URL of the scripts:
//
//     <script type="importmap">{"imports": {"islands/": "/islands/"}}</script>
//
// The script of `<quantity-picker>` is `islands/quantity-picker.js`. Its default export
// is the class of the element.

const asked = new Set(["aria-live"]);

function load(root) {
  if (root.nodeType !== Node.ELEMENT_NODE) return;
  for (const element of [root, ...root.querySelectorAll(":not(:defined)")]) {
    const { localName: name } = element;
    if (!name.includes("-") || asked.has(name) || customElements.get(name)) continue;
    asked.add(name);
    define(name).catch(reportError);
  }
}

async function define(name) {
  let script;
  try {
    script = import.meta.resolve(`islands/${name}.js`);
  } catch {
    return; // The import map has no script for this element.
  }
  const { default: island } = await import(script);
  if (island && !customElements.get(name)) customElements.define(name, island);
}

// The HTML of a later change can have a new island.
new MutationObserver((records) => {
  for (const { addedNodes } of records) addedNodes.forEach(load);
}).observe(document.documentElement, { childList: true, subtree: true });

load(document.documentElement);
