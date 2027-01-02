# Changelog

## Unreleased

The first version:

- `ARIA.Live`: a page that shows each change at once.
- `ARIA.Template`: the templates, with the syntax `{{value}}` of the proposals for the
  element `<template>`. Each value in text can change alone, with no mark in the template.
- The values of the document change too, with no load of the page: the title, the icon, the
  data of a search engine, and the active link of a menu.
- An element with a value in an attribute changes alone.
- A value in a script of JSON is JSON.
- Components with a declarative shadow root, and no script.
- A change keeps the focus: it goes to the new element with the same `id`, or to its nearest
  parent with an `id`.
- One process for a page: `init/1` runs one time for a page that the user opens.
- A promise in the state becomes its value. The browser shows the page at once, and the slow
  data comes at the end of the same HTML, or as an event.
- `{:reset, state}` from `submit/2` resets the form in the browser: a form for a new item is
  empty after its work.
- The browser connects again by itself after a lost connection. The process waits 15 seconds
  for it, thus the state and the typed text stay.
- A form with the method GET is a live search: each key changes the URL. While a request is on
  its way, only the last key waits, thus the server does not do the work for each key.
- When the answer to a form or to a search needs more than 1 second, the script tells it to the
  browser with the Navigation API. The browser can then show that the page loads, as for a link.
- The process of a page stops at once when the user closes the page.
- A page that stops again and again gets a longer delay before each new connection.
- A page that did no work for 5 seconds uses less memory. The parts of a long list are
  compressed while the page waits.
- In a list, a change makes only the text of the items with different values. A click in a
  list of 1,000 rows needs 1 ms of the processor.
- The stream of events is compressed with Zstandard for a browser that can read it. A sort of
  1,000 rows sends 18 KB, and not 425 KB.
- A template gives a warning when it compiles for a picture with no `alt`, a field with no
  label, a button with no name, a page with no language, and a wrong attribute of WAI-ARIA.
- `aria-expanded="{{true}}"`, and the other attributes with the values "true" and "false", get
  these texts.
- `ARIA.Test`: a test of a page does what a person does. It finds an element by its role and its
  name, and it fails for a page that a person with a screen reader cannot use. The tests
  compare it with Chrome, Firefox, and WebKit. The guide "Tests" tells more.
- The guide "Accessibility", and the two examples pass the checks of axe.
- `examples/benchmark`: the same pages with `ARIA.Live` and with Phoenix LiveView, and a task
  that measures the two.
- A page can use the templates `~H` of Phoenix LiveView, with no dependency on it.
