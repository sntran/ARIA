// The script of `ARIA.Live`. The server sends each change of the page as a server-sent
// event, with a `<template for>` for each place. The page sends each form, command, and
// link as a request. The specifications are `tla/LivePage.tla` and `tla/FirstPage.tla`.

// The name of the page on the server, and the version that the browser shows: `name/version`.
let id = last(), url = new URL(location);
let stream, page, opened, connected = false, delay = 0, visited, complete;
let requests = Promise.resolve(), waiting = 0, typed;
// A change waits for all the HTML.
let changes = parsed().then(late).catch(reportError);

const name = () => id.split("/")[0];
const version = (id) => id.split("/")[1];
// The third part of a version is the document around the page, with no places.
const frame = (version) => version.split(".")[2];

document.querySelector("aria-live").style.display = "contents";

// The HTML can have values that come later at its end. After each one, an empty element has
// the `id` of the page.
function last() {
  return [...document.querySelectorAll("aria-live")].at(-1).getAttribute("page");
}

// The browser has all the HTML. The server ends it when the stream of events connects. But in
// Chrome, the document of a lost connection loads with no end: then a time ends it.
function parsed() {
  return new Promise((resolve) => {
    if (document.readyState !== "loading") resolve();
    document.addEventListener("readystatechange", resolve);
    complete = () => setTimeout(resolve, 5_000);
  });
}

// The templates of a browser that does not have `<template for>`.
function late() {
  for (const template of document.querySelectorAll("body > template[for]")) replace(template);
}

// A stream of events for the current URL. Each event has the new `id`, and the first one has
// the version of the page on the server.
function connect() {
  stream?.close();
  wait();
  const source = stream = new EventSource(address(`aria-page=${id}`));
  const first = delay === 0 && !connected;
  let since = Infinity;
  // WebKit can start a closed stream again, for a page that comes back from its memory.
  const on = (type, step) => source.addEventListener(type, (event) => {
    source === stream ? step(event) : source.close();
  });
  on("page", ({ data, lastEventId }) => {
    // The server has a new version of the application.
    if (!first && frame(data) !== frame(id)) return location.reload();
    if (complete) {
      complete();
      complete = undefined;
      // The network lost a part of the HTML.
      change(() => version(last()) === version(lastEventId) || location.reload());
    }
    id = lastEventId;
    connected = true;
    since = performance.now();
    open(true);
  });
  on("url", ({ data }) => change(() => visited?.(data)));
  on("message", ({ data, lastEventId }) => {
    id = lastEventId;
    change(async () => {
      const { activeElement } = document;
      const parents = ids(activeElement);
      await patch(data);
      if (!activeElement?.isConnected) focus(parents);
    });
  });
  // After a lost connection, the browser connects again by itself, and sends the last `id`:
  // the page on the server waits for it. But the browser does this only for the first URL.
  // When that page went away, the server ends the stream, and the script opens a new one.
  on("error", () => {
    wait();
    if (source.readyState !== EventSource.CLOSED) return;
    // A page that stops again and again gets a longer delay.
    if (performance.now() - since > 5_000) delay = 0;
    if (delay > 0) open(connected = false);
    setTimeout(connect, delay);
    delay = Math.min(delay * 2 + 250, 10_000);
  });
}

// The requests wait for a page on the server. With `false`, they go as with no script.
function wait() {
  if (!opened) page = new Promise((resolve) => (opened = resolve));
}

function open(result) {
  opened?.(result);
  opened = undefined;
}

// The server removes this parameter. An `EventSource` cannot have its own header fields.
function address(parameter) {
  const { pathname, search } = url;
  return pathname + search + (search ? "&" : "?") + parameter;
}

// The browser closes the page, or goes to a different one: the page on the server stops at
// once. A request on its way could come after this one: then it stops after a short time.
// The current URL can have no page of `ARIA.Live`, but the first one always has it.
const closed = address("aria-closed=");
addEventListener("pagehide", () => {
  stream.close();
  if (!waiting && name()) fetch(closed + name(), { keepalive: true }).catch(() => {});
});

// The button Back can show this page again from the memory of the browser.
addEventListener("pageshow", ({ persisted }) => {
  if (!persisted) return;
  url = new URL(location);
  connect();
});

// The changes go in the page one after the other.
function change(step) {
  changes = changes.then(step).catch(reportError);
}

// Each request waits for the one before it: the server gets them in their sequence.
function request(step) {
  waiting++;
  const timer = setTimeout(slow, 1_000);
  const answer = requests.then(step).finally(() => {
    waiting--;
    clearTimeout(timer);
  });
  requests = answer.catch(() => {});
  return answer;
}

// The browser can show the user that the page waits for the answer of a slow form or search.
// It shows this only for a navigation: this one keeps the page, and ends with the last answer.
// A fast request has none: for a screen reader, the end of a navigation is the load of a page.
// A link has its own navigation, and a new one would stop it.
function slow() {
  if (window.navigation?.transition === null) navigation.reload({ info: answers });
}

async function answers() {
  while (waiting) await requests;
}

async function submit(href, body, reset) {
  if (connected && (await page)) {
    const { status } = await fetch(href, { method: "POST", body, headers: { "aria-live": name() } });
    if (status === 205) reset?.();
    if (status === 204 || status === 205) return;
    // After a fault, the form can have done its work: it does not go again.
    if (status !== 410) throw new Error(`The server answered the form with ${status}.`);
  }
  // The page has no process, thus the request did nothing: the form goes as with no script.
  await fetch(href, { method: "POST", body });
  if (!connected) location.reload();
}

const send = (body, reset) => {
  const { href } = url;
  request(() => submit(href, body, reset)).catch(reportError);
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
  send(files ? data : new URLSearchParams(data), resets(form));
});

// Gives the function that resets the form. The text that the user types after the click
// stays, with no text of the form that the browser sent.
function resets(form) {
  const text = "textarea, input:not([type=file])";
  const fields = [...form.elements].filter((field) => field.matches(text));
  const sent = fields.map((field) => field.value);
  return () => {
    const typed = fields.map((field, index) => field.value.replace(sent[index], ""));
    // In a form with a button of the name "reset", `form.reset` is that button.
    HTMLFormElement.prototype.reset.call(form);
    fields.forEach((field, index) => typed[index] && (field.value = typed[index]));
  };
}

// A reset replaces the content of each `<output>` in the form, with the markers of its
// places. Thus these elements are not in the form at that time: no form has this name.
document.addEventListener("reset", ({ target: form }) => {
  for (const output of [...form.elements].filter(({ localName }) => localName === "output")) {
    const owner = output.getAttribute("form");
    output.setAttribute("form", "aria-no-form");
    setTimeout(() => owner === null ? output.removeAttribute("form") : output.setAttribute("form", owner));
  }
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
  const { info, destination, navigationType: type, signal } = event;
  if (info === answers) {
    return event.intercept({ focusReset: "manual", scroll: "manual", handler: answers });
  }
  const to = new URL(destination.url);
  if (!connected || !event.canIntercept || to.origin !== url.origin) return;
  // A script changed the URL with `history`: this is not a visit.
  if (type === "reload" || event.hashChange || (destination.sameDocument && type !== "traverse")) return;
  if (event.formData || event.downloadRequest !== null) return;

  typed?.abort();
  event.intercept({ handler: () => visit(to, type, signal, { signal }) });
});

// The page on the server goes to the URL. The `signal` tells that a later visit takes its place.
async function visit(to, type, signal, options) {
  url = to;
  const path = to.pathname + to.search;
  const shown = new Promise((resolve) => (visited = (now) => now === path && resolve()));
  const status = await request(async () => {
    if (!(await page) || signal.aborted) return;
    const headers = { "aria-live": name() };
    return (await fetch(to, { headers, redirect: "manual", ...options }).catch(() => ({}))).status;
  });
  if (signal.aborted) return;
  // The URL is not a page with the same document, or the process went away.
  if (status !== 204) return load(type);
  await shown;
  for (const form of document.forms) if (here(form, "get")) fill(form.elements);
}

// The browser loads the current URL. For a link, the history already has an entry for it, but
// with the document of this page: after a reload, the button Back would show nothing new. Thus
// the browser goes back to this page first, and then opens the URL as a usual link.
function load(navigationType) {
  const { href } = url;
  connected = false;
  if (navigationType !== "push") return location.reload();
  addEventListener("popstate", () => (location.href = href), { once: true });
  history.back();
}

// The fields of a search have the values of the URL. The others keep the ones of the server.
function fill(fields) {
  for (const field of fields) {
    if (/^(submit|image|reset|button|hidden|file)$/.test(field.type)) continue;
    const values = url.searchParams.getAll(field.name);
    if (["checkbox", "radio"].includes(field.type)) field.checked = values.includes(field.value);
    else if (field.matches("input[name], textarea[name]")) field.value = values[0] ?? "";
  }
}

// A form with the method GET is a search: each key changes it, and the URL. This is not a
// navigation: it would be the load of a page for a screen reader. While a request is on its
// way, only the last key waits for it.
document.addEventListener("input", ({ target: { form } }) => {
  if (!form || !connected || !here(form, "get")) return;
  history.replaceState(history.state, "", `?${new URLSearchParams(new FormData(form))}`);
  typed?.abort();
  typed = new AbortController();
  visit(new URL(location), "replace", typed.signal).catch(reportError);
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
