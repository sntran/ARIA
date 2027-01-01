# Components

A component is a function that gives HTML. It needs no script: the server gives its first
HTML, and the browser has the elements that keep a state.

## A component with its own look

A [declarative shadow root](https://html.spec.whatwg.org/multipage/scripting.html#attr-template-shadowrootmode)
gives the component its layout and its style. The browser makes the shadow root when it
reads the HTML:

```elixir
def card(product) do
  ~HTML"""
  <product-card>
    <template shadowrootmode="open">
      <style>
        :host { display: grid; gap: 1rem; border: 1px solid }
        ::slotted(h1) { margin: 0 }
      </style>
      <slot name="title"></slot>
      <div>In stock: <slot name="stock"></slot></div>
      <slot></slot>
    </template>
    <h1 slot="title"><%= product.name %></h1>
    <output slot="stock"><%= place "stock", product.stock %></output>
    <form method="post">
      <label>Quantity <input type="number" name="count" value="1" min="1"></label>
      <button>Add</button>
    </form>
  </product-card>
  """
end
```

The style has no effect on the rest of the page, and the style of the page has no effect
on the shadow root. The name `product-card` needs a hyphen, but no definition.

## What goes where

| In the shadow root | In the page, as children of the element |
| --- | --- |
| The layout, the style, the decoration | The text, the controls, the forms |
| A text that never changes | Each place |

There are three reasons for this rule:

- **The changes.** `ARIA.Live` changes only the places of the page. A change of
  a place keeps the shadow root, the text in an input, and the focus. `live.js` reports an
  error for a place in a shadow root.
- **The forms.** The event `submit` stays in its shadow root. The browser then sends
  the form as with no script.
- **The accessibility.** The attributes `for`, `commandfor`, `aria-labelledby`, and
  `aria-describedby` find an element only in the same tree.

Each use of the component has a copy of its shadow root in the HTML. For a list with many
items, put one shadow root around the list, or use a style of the page.

## A state in the browser

Use an element that keeps its state itself. A click then needs no request and no script:

| Need | Element |
| --- | --- |
| A quantity | `<input type="number">`, or `type="range"` |
| A text that opens and closes | `<details>`; with the same `name`, only one is open |
| A dialog | `<dialog>`, and `<button command="show-modal" commandfor="…">` |
| A menu or a hint | The attribute `popover`, and `<button popovertarget="…">` |
| A choice that changes the look | A checkbox or a radio button, and `:has(:checked)` in the style |

The change goes to the server with the form, or with a command: see `ARIA.Live`.

## When a script is necessary

A map or a drawing needs a script. Define a usual
[custom element](https://html.spec.whatwg.org/multipage/custom-elements.html), and load
its module in `c:ARIA.Live.document/2`. The constructor finds the shadow root of the
server in `this.shadowRoot`:

```javascript
customElements.define("world-map", class extends HTMLElement {
  constructor() {
    super();
    this.canvas = this.shadowRoot.querySelector("canvas");
  }
});
```

The element gets its data from its children, and sends a command to the server with
`this.dispatchEvent(new CommandEvent("command", { command: "--select", source: this }))`.
Its property `value` is the value of the command.
