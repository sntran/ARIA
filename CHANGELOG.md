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
- `{:reset, state}` from `submit/2` resets the form in the browser: a form for a new item is
  empty after its work.
- The browser connects again by itself after a lost connection. The process waits 15 seconds
  for it, thus the state and the typed text stay.
- The process of a page stops at once when the user closes the page.
- A page that did no work for 5 seconds uses less memory.
- A page can use the templates `~H` of Phoenix LiveView, with no dependency on it.
