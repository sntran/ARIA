# ARIA and LiveView

The same pages two times: with `ARIA.Live`, and with Phoenix LiveView. A task measures the two,
and a page shows the results and the two libraries side by side.

```shell
mix deps.get
MIX_ENV=prod mix run --no-halt
```

Open <http://localhost:4000>. The pages are:

| Page | Files |
| --- | --- |
| A counter | `lib/benchmark/aria/counter.ex`, `lib/benchmark/live_view/counter.ex` |
| 1,000 products, with a search, a sort, and a button in each row | `products.ex` in the two directories |
| The same products with a usual list of LiveView, not a stream | `lib/benchmark/live_view/list.ex` |
| A chat | `chat.ex` in the two directories |

## The results

Less is better in each row, and the best values are bold. The numbers are from one computer with
4 cores, Erlang/OTP 29.2, Elixir 1.20.5, Phoenix LiveView 1.2.18, and the branch `main` of `Web`. They
change with the computer, but the relation stays.

### What the user sees on a slow network

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Time until the page is live | **428 ms** | 693 ms |
| Time from a click to the change | **105 ms** | **105 ms** |

### The first visit

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Script of the library | **4.1 KB** | 50.5 KB |
| HTML and script until the page is live | **5.7 KB** | 52.4 KB |

### 1,000 products

| Measure | ARIA | LiveView, a stream | LiveView, a usual list |
| --- | ---: | ---: | ---: |
| Open the page: bytes to the browser | **15.3 KB** | 176 KB | 129 KB |
| Open the page: processor time | **8.6 ms** | 12.8 ms | 11.7 ms |
| Click in one row: processor time | 850 µs | **60 µs** | 1.3 ms |
| Click in one row: bytes to the browser | 510 B | 291 B | **130 B** |
| Search: processor time | 5.9 ms | 4.8 ms | **3.4 ms** |
| Search: bytes to the browser | **7.4 KB** | 90.8 KB | 54.0 KB |
| Sort: processor time | 10.0 ms | 8.7 ms | **2.2 ms** |
| Sort: bytes to the browser | 17.1 KB | 165 KB | **9.9 KB** |
| Memory of an idle page | 87.1 KB | **40.6 KB** | 326 KB |
| After a lost connection: bytes to the browser | **627 B** | 165 KB | 118 KB |
| After a lost connection: processor time | **960 µs** | 9.4 ms | 7.6 ms |

### A counter

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Open the page: processor time | **1.3 ms** | **1.4 ms** |
| Click: processor time | 402 µs | **52 µs** |
| Click: bytes to the server | 813 B | **103 B** |
| Click: bytes to the browser | 481 B | **99 B** |
| Memory of an idle page | 59.8 KB | **40.0 KB** |

### A chat

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Open the page: bytes to the browser | **2.2 KB** | 8.2 KB |
| Send a message: processor time | 575 µs | **110 µs** |
| A message for 400 pages: processor time for each page | 130 µs | **28 µs** |
| A message for 400 pages: time until all have it | 29.5 ms | **8.2 ms** |

## What the results tell

**ARIA is better for a visit.** Its script is small, and the page is live earlier. The server makes
each page one time, and not two times. After a lost connection, the page goes on with its state: the
server sends nothing again.

**LiveView is better for the work of the server after that.** A click is a request of HTTP in ARIA,
with its header fields, its cookie, and all plugs of the application. Bandit and Plug alone need
approximately 60 µs for such a request: this is already as much as a full click in LiveView, which is
a short message in a WebSocket that is open. The user does not see this difference: a click on a slow
network needs the same time in the two libraries.

**LiveView needs less work for a message to many pages, and less memory for a small page.** Each page of
ARIA makes its list again and finds the change: this is approximately half of its work for a message. A
stream of LiveView gets the new message from the code of the page, and does nothing for the others. The
stream of events of a page is a response of HTTP with its own processes, thus an idle page needs
approximately 20 KB more.

**A list has a different cost in each form.**

- The page of ARIA is a `for`, and the library finds the changes.
- A usual list in LiveView has the same form. A click needs more work than in ARIA, and the page needs
  almost four times the memory. A sort is much better there: the browser moves its rows, and the server
  sends only their new sequence. No Web Standard has a command to move an element in a stream of HTML,
  thus ARIA sends the rows again.
- A stream of LiveView is the best one for a click, and needs the least memory. The code of the page must
  then tell each change of the list, because the process forgets the rows.

## How it measures

```shell
mix benchmark              # all cases, and it writes results.json
mix benchmark click sort   # only these cases
```

- The two libraries use one server, one endpoint of Phoenix with the plugs of a new application,
  one session, and the same HTML. They have their default settings, as in production.
- The server runs in its own VM with 2 schedulers. Its processor time has nothing of the clients.
- The clients are in `lib/benchmark/client.ex`. They open a page with raw TCP connections and the
  header fields of Chrome, and do the same steps as the script of each library. Thus the bytes
  are the ones on the wire.
- Each case runs three times for each library, in turns. The result is the median. The tables have the
  median of three runs of the task, because the speed of a computer changes with the time.
- The memory is the one of the server after 25 seconds with no work, with 200 open pages.
- `browser.js` measures in Chromium through a slow network, `lib/benchmark/slow_network.ex`: 50 ms in
  each direction, and 1.25 MB in a second.

The messages of LiveView have no compression by default. With the setting `compress: true` of its
WebSocket, a click in a row receives 15 B, a search 13.6 KB, and a sort 25.1 KB. The sort then needs
approximately 1.5 times the processor time. ARIA compresses each event for a browser that can read
Zstandard, such as Chromium and Firefox. A different browser gets these events with no compression: a
sort then receives 425 KB.
