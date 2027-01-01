# The board

A team board, as an example of a larger application with ARIA and Web: tickets in columns,
comments, a live search, an import, an API, and a second server that follows the first one.
Each person sees each change at once.

It has one script of 20 lines, for the drag of a card. All the other work is HTML, CSS,
and Elixir.

```shell
mix deps.get
mix assets.build
mix run --no-halt
```

Open <http://localhost:4000> in two browsers, and write a different name in each one. The
style comes from [tailwind.com](https://github.com/sntran/tailwind.com): Tailwind CSS in
one file, with no Node.js. It needs Erlang/OTP 29 and Elixir 1.20.

## For a developer who uses LiveView

| With LiveView | Here | The standard | File |
| --- | --- | --- | --- |
| `mount/3`, two times, and `connected?/1` | `init/1`, one time | | `home.ex` |
| A new `mount/3` after a lost connection | The same process: the state stays for 15 seconds | Server-sent events, `Last-Event-ID` | |
| `phx-click`, `phx-submit` | A form with the method POST | HTML forms | `home.ex` |
| A new `id`, or a hook, for an empty form | `{:reset, state}` from `submit/2` | Status 205, `form.reset()` | `home.ex` |
| `phx-change` of a search | A form with the method GET: each key changes the URL | Navigation API | `home.ex` |
| `<.link patch>`, `<.link navigate>` | `<a href>` | Navigation API | `home.ex` |
| `stream/4` | A `for` in the template, with an `id` for each item | `<template for>` | `home.ex` |
| `Phoenix.PubSub` | A channel | `BroadcastChannel` | `tickets.ex` |
| `Phoenix.Presence` | A process with a monitor for each page | | `people.ex` |
| `JS.show`, a modal component | `<dialog>`, `popover`, and `command` | HTML | `ticket_page.ex` |
| A hook with a library for the drag | A script of 20 lines | HTML Drag and Drop | `board.js` |
| `allow_upload/3` | A form with a file | `FormData`, `File` | `import.ex` |
| `Task.async` with progress | Streams with backpressure, and a stop button | Streams, Compression, `AbortController` | `import.ex` |
| `Phoenix.Token` | A signature | Web Crypto | `signature.ex` |
| `<.live_title>`, and a hook for the icon | Values in the document | `<title>`, `<link rel="icon">` | `layout.ex` |
| A cluster, or Redis | `fetch` and `EventSource` | Fetch, server-sent events | `leader.ex` |

With no script in the browser, all of it works too, but not the drag: each card also has a
menu, for the keyboard and for a screen reader.

## The parts

- `lib/board.ex`: the routes, and a policy that permits no script in the HTML.
- `lib/board/tickets.ex`: the data. One process does the actions, and the pages read a table
  of ETS.
- `lib/board/home.ex`, `lib/board/ticket_page.ex`: the two pages.
- `lib/board/layout.ex`: the document, and the components with the classes of Tailwind.
- `lib/board/people.ex`: who is here, and who edits a ticket. A page that the user closes
  leaves the list at once.
- `lib/board/session.ex`: the name of the user, in a cookie with a signature.
- `lib/board/import.ex`: the import, in the background.
- `lib/board/api.ex`, `lib/board/feed.ex`: the API, the export, and the events.
- `lib/board/leader.ex`: the connection to a different board.

The data is in memory: a stop of the server removes it. Each person can select each name:
add a true sign-in before you use it for a team.

## Two servers, one board

The second server gets the tickets of the first one, and sends each change there. The two
servers need no Erlang distribution: only HTTP, and the same secret.

```shell
SECRET=abc PORT=4000 mix run --no-halt
SECRET=abc PORT=4001 LEADER=http://localhost:4000 mix run --no-halt
```

Stop the first server: a page of the second one tells that it does not answer, and keeps the
text of the user. Start it again, and the second server connects by itself.

## The API

```shell
curl http://localhost:4000/api/tickets
curl --no-buffer http://localhost:4000/api/events
curl http://localhost:4000/api/export | gunzip
```

An action needs a signature: see `Board.API` and `Board.Signature`.

## The cost

Measured on 4 processor cores, with 100 open pages over HTTP in the same VM as the server.
Each page shows 60 cards:

| | 3,000 tickets | 10,000 tickets |
| --- | --- | --- |
| A change is on half of the pages after | 32 ms | 48 ms |
| A change is on all pages after | 44 ms | 59 ms |
| The import of the file, with no open page | 0.14 s | 0.4 s |

Each page reads only the cards that it shows: see `Board.Tickets.column/3`.
