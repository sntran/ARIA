# Islands

`ARIA.Live` sends each click to the server. Some work must stay in the browser: a
quantity, a menu, a drawing, or a map. An island is a part of the page with its own
script, in a page of HTML from the server.

An island is a [custom element](https://html.spec.whatwg.org/multipage/custom-elements.html).
The browser loads its script only when the page has the element. The library adds no
framework and no build step. A page can have islands with no `ARIA.Live`.

## An island

Put the element in the page, in a template or in a file of HTML:

```html
<quantity-picker>In stock: 5</quantity-picker>
```

Its script is a file with the name of the element. The default export is its class:

```javascript
// islands/quantity-picker.js
export default class extends HTMLElement {
  #count = 1;

  constructor() {
    super();
    this.attachShadow({ mode: "open" }).innerHTML = `
      <output>1</output>
      <button aria-label="One more">+</button>
      <slot></slot>`;
    this.shadowRoot.querySelector("button").addEventListener("click", () => {
      this.shadowRoot.querySelector("output").value = ++this.#count;
    });
  }
}
```

The document has an import map with the place of the scripts, and `islands.js`:

```html
<script type="importmap">{"imports": {"islands/": "/islands/"}}</script>
<script type="module" src="/aria/islands.js"></script>
```

The routes give the two:

```elixir
plug Plug.Static, at: "/islands", from: {:my_app, "priv/islands"}

get "/aria/:file", to: ARIA
```

With this map, each custom element of the page needs a file in `/islands/`. When the page
has also elements with a different source, name each island in the map:

```html
<script type="importmap">
  {"imports": {"islands/quantity-picker.js": "/islands/quantity-picker.js"}}
</script>
```

## The first HTML

The browser shows the children of the element before the script comes, and also with no
script. The server can also give the HTML of the shadow root:

```html
<quantity-picker>
  <template shadowrootmode="open">
    <output>1</output> <button aria-label="One more">+</button> <slot></slot>
  </template>
  In stock: 5
</quantity-picker>
```

The class then finds its HTML in `this.shadowRoot`, and does not call `attachShadow`.

## Data from the server

The shadow root belongs to the island. The children of the element belong to the server.
Put a place in the children, and the server changes it while the island keeps its state:

```elixir
~HTML"""
<quantity-picker>In stock: <%= place "picker", product.stock %></quantity-picker>
"""
```

The island shows the children in its `<slot>`, and can listen to the event `slotchange`,
or read them with a `MutationObserver`.

Do not put data that changes in an attribute, or in the shadow root. A place cannot be
in an attribute: the change replaces the place around the element, and the island starts
again.

## Events to the server

An island in a page of `ARIA.Live` sends a command, as a button does:

```javascript
get value() {
  return String(this.#count);
}

add() {
  this.dispatchEvent(new CommandEvent("command", { command: "--add", source: this }));
}
```

The page gets the name and the value:

```elixir
@impl ARIA.Live
def submit(%{"add" => count}, state), do: add(String.to_integer(count), state)
```

For more than one value, put a `<form method="post">` in the children of the element.
