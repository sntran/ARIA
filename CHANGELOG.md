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
- A page that changed before its connection keeps the text in its forms.
- A page can use the templates `~H` of Phoenix LiveView, with no dependency on it.
