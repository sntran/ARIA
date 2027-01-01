// A card that goes to a column by drag: the drop clicks the button in the menu of the card.
const type = "text/x-ticket";
const column = ({ target, dataTransfer }) =>
  dataTransfer.types.includes(type) && target.closest?.("[data-column]");

document.addEventListener("dragstart", ({ target, dataTransfer }) => {
  if (target.matches?.("[draggable]")) dataTransfer.setData(type, target.id);
});

document.addEventListener("dragover", (event) => {
  if (column(event)) event.preventDefault();
});

document.addEventListener("drop", (event) => {
  const { column: name } = column(event)?.dataset ?? {};
  if (!name) return;
  event.preventDefault();
  const card = document.getElementById(event.dataTransfer.getData(type));
  card?.querySelector(`button[name=move][value$=" ${name}"]`)?.click();
});
