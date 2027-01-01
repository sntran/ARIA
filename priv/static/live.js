// The script of `ARIA.Live`. The server sends each change of the page as a server-sent
// event, with a `<template for>` for each place. The page sends each form, command, and
// link as a request. The specification is `tla/LivePage.tla`.

const live = document.querySelector("aria-live");
let version = live.getAttribute("version"), url = new URL(location);
let stream, page, opened, connected = false, delay = 0, visited;
let changes = Promise.resolve(), requests = Promise.resolve();

// The third part of a version is the document around the page, with no places.
const frame = (version) => version.split(".")[2];

live.style.display = "contents";

// A stream of events for the current URL. Its first event has the name of the page on the
// server, and the version of the page there.
function connect() {
  opened?.();
  page = new Promise((resolve) => (opened = resolve));
  const source = stream = new EventSource(address());
  const first = delay === 0 && !connected;
  source.addEventListener("page", ({ data }) => {
    const [name, current] = data.split(" ");
    // The server has a new version of the application.
    if (!first && frame(current) !== frame(version)) return location.reload();
    opened(name);
    connected = true;
    delay = 0;
  });
  source.addEventListener("url", ({ data }) => change(() => visited?.(data)));
  source.onmessage = ({ data, lastEventId }) => change(async () => {
    const { activeElement } = document;
    const parents = ids(activeElement);
    await patch(data);
    version = lastEventId;
    if (!activeElement?.isConnected) focus(parents);
  });
  // The browser can connect again by itself, but only to the first URL.
  source.onerror = () => {
    source.close();
    if (source !== stream) return;
    connected = false;
    opened();
    setTimeout(connect, (delay = Math.min(delay * 2 + 250, 10_000)));
  };
}

// The server removes this parameter. An `EventSource` cannot have its own header fields.
function address() {
  const { pathname, search } = url;
  return `${pathname}${search}${search ? "&" : "?"}aria-version=${version}`;
}

// The changes go in the page one after the other.
function change(step) {
  changes = changes.then(step).catch(reportError);
}

// Each request waits for the one before it: the server gets them in their sequence.
function request(step) {
  const answer = requests.then(step);
  requests = answer.catch(() => {});
  return answer;
}

async function submit(href, body) {
  const name = connected && (await page);
  if (name) {
    const { status } = await fetch(href, { method: "POST", body, headers: { "aria-live": name } });
    if (status === 204) return;
    // After a fault, the form can have done its work: it does not go again.
    if (status !== 410) throw new Error(`The server answered the form with ${status}.`);
  }
  // The page has no process, thus the request did nothing: the form goes as with no script.
  await fetch(href, { method: "POST", body });
  if (!connected) location.reload();
}

const send = (body) => {
  const { href } = url;
  request(() => submit(href, body)).catch(reportError);
};

// The fields of a form, with the button of the click. The form can also be in the document
// around the page. With no connection, or for a form of a different URL, the browser sends
// the form as usual.
document.addEventListener("submit", (event) => {
  const { target: form, submitter } = event;
  if (!connected || !here(form, "post", submitter)) return;
  event.preventDefault();
  const data = new FormData(form, submitter);
  const files = [...data.values()].some((value) => typeof value !== "string");
  send(files ? data : new URLSearchParams(data));
});

// Tells if a form of the page has this method and the URL of the page. The attributes give
// them: for a form with a button of the name "action", `form.action` is that button.
function here(form, method, submitter) {
  const attribute = (name) => submitter?.getAttribute("form" + name) ?? form.getAttribute(name);
  const { origin, pathname, search } = new URL(attribute("action") ?? "", url);
  return (attribute("method") ?? "get").toLowerCase() === method
    && origin === url.origin && pathname === url.pathname && ["", url.search].includes(search);
}

// `<button command="--more" commandfor="stock" value="3">` sends the same fields as the
// button of a form `<button name="more" value="3">`.
document.addEventListener("command", ({ command, source }) => {
  if (command.startsWith("--")) send(new URLSearchParams({ [command.slice(2)]: source.value ?? "" }));
}, true);

// This event comes for each link and search of the page, and for the buttons Back and
// Forward. With no connection, or in a browser that does not have the event, the browser
// loads the page as usual.
window.navigation?.addEventListener("navigate", (event) => {
  const { origin, pathname, search } = new URL(event.destination.url);
  if (!connected || !event.canIntercept || origin !== url.origin) return;
  if (event.navigationType === "reload" || event.hashChange) return;
  if (event.formData || event.downloadRequest !== null) return;

  // After the handler, the browser sets the focus and the scroll position, as for
  // a new page. A key in a search keeps them.
  const after = event.info === "key" ? "manual" : "after-transition";
  const handler = () => visit(event, pathname + search);
  event.intercept({ focusReset: after, scroll: after, handler });
});

async function visit({ destination, signal }, path) {
  url = new URL(destination.url);
  const shown = new Promise((resolve) => (visited = (to) => to === path && resolve()));
  await request(async () => {
    if (signal.aborted) return;
    const headers = { "aria-live": await page }, options = { headers, redirect: "manual", signal };
    const { status } = await fetch(url, options).catch(() => ({}));
    // The URL is not a page with the same document, or the process went away.
    if (status !== 204 && !signal.aborted) location.reload();
  });
  await shown;
  if (signal.aborted) return;
  for (const form of document.forms) if (here(form, "get")) fill(form.elements);
}

// The fields of a search have the values of the URL.
function fill(fields) {
  for (const field of fields) {
    const values = url.searchParams.getAll(field.name);
    if (["checkbox", "radio"].includes(field.type)) field.checked = values.includes(field.value);
    else if (field.matches("input[name], textarea[name]")) field.value = values[0] ?? "";
  }
}

// A form with the method GET is a search: each key changes it, and the URL.
document.addEventListener("input", ({ target: { form } }) => {
  if (!form || !connected || !here(form, "get")) return;
  const search = new URLSearchParams(new FormData(form));
  window.navigation?.navigate(`?${search}`, { history: "replace", info: "key" });
});

function patch(html) {
  const { body } = document;
  if ("streamAppendHTMLUnsafe" in body) {
    // The HTML parser puts the content of each `<template for>` in its place. In the body,
    // it also finds the places of `<head>`.
    const writer = body.streamAppendHTMLUnsafe().getWriter();
    writer.write(html);
    return writer.close().then(() => {
      // A template whose place is not in this page stays at the end.
      for (const template of body.querySelectorAll(":scope > template[for]")) missing(template);
    });
  } else {
    const templates = document.createElement("template");
    // This method also makes the shadow root of `<template shadowrootmode>`.
    templates.setHTMLUnsafe ? templates.setHTMLUnsafe(html) : (templates.innerHTML = html);
    for (const template of [...templates.content.children]) replace(template);
  }
}

// The names of an element and of its parents.
function ids(element) {
  const names = [];
  for (; element; element = element.parentElement) if (element.id) names.push(element.id);
  return names;
}

// A change removed the element with the focus. The focus goes to the new element with the
// same `id`, or to the first control in it. If there is none, a parent does the same.
function focus(names) {
  for (const name of names) {
    const element = document.getElementById(name);
    const controls = element?.querySelectorAll("a[href], button, input, select, textarea, summary, [tabindex]") ?? [];
    for (const control of element ? [element, ...controls] : []) {
      control.focus();
      if (document.activeElement === control) return;
    }
  }
}

// For example, a different script removed it, or the page has a table with no `<tbody>`.
function missing(template) {
  template.remove();
  reportError(new Error(`The page has no place "${template.getAttribute("for")}".`));
}

// The other functions are for a browser that does not have `<template for>`. They
// do the same steps as the HTML parser.
function replace(template) {
  const name = `name="${template.getAttribute("for")}"`;
  const nodes = document.createTreeWalker(document, NodeFilter.SHOW_COMMENT | NodeFilter.SHOW_PROCESSING_INSTRUCTION);
  while (nodes.nextNode()) {
    const first = nodes.currentNode;
    if (!marker(first).includes(name)) continue;

    const range = new Range();
    range.setStartBefore(first);
    range.setEndAfter(end(first));
    range.deleteContents();
    range.insertNode(template.content);
    return;
  }
  missing(template);
}

// The text of a marker, such as `?end`. Such a browser reads it as a comment.
function marker(node) {
  if (node.nodeType === Node.PROCESSING_INSTRUCTION_NODE) return `?${node.target} ${node.data}`;
  return node.nodeType === Node.COMMENT_NODE ? node.data : "";
}

// The last node of a place. A place can have other places in it.
function end(first) {
  if (marker(first).startsWith("?marker")) return first;
  let level = 0;
  for (let node = first; node; node = node.nextSibling) {
    if (marker(node).startsWith("?start")) level++;
    if (marker(node).startsWith("?end") && --level === 0) return node;
  }
  return first.parentNode.lastChild;
}

connect();
