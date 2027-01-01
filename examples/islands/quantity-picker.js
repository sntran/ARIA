// An island: the browser has the quantity, with no request for each click. The shadow
// root is the island's own HTML, and the server changes only the elements around the slot.

export default class extends HTMLElement {
  #count = 1;

  constructor() {
    super();
    this.attachShadow({ mode: "open" }).innerHTML = `
      <button id="less" aria-label="One less">-</button>
      <output>1</output>
      <button id="more" aria-label="One more">+</button>
      <button id="add">Add to the stock</button>
      <slot></slot>`;
    this.shadowRoot.addEventListener("click", ({ target: { id } }) => {
      if (id === "add") return this.#add();
      this.#count = Math.max(1, this.#count + ({ less: -1, more: 1 }[id] ?? 0));
      this.shadowRoot.querySelector("output").value = this.#count;
    });
  }

  get value() {
    return String(this.#count);
  }

  // The same event as `<button command="--more" value="3">`.
  #add() {
    this.dispatchEvent(new CommandEvent("command", { command: "--more", source: this }));
  }
}
