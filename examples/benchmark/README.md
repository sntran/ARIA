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
| Time until the page is live | **423 ms** | 685 ms |
| Time from a click to the change | **105 ms** | **104 ms** |

### The first visit

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Script of the library | **3.8 KB** | 50.5 KB |
| HTML and script until the page is live | **5.5 KB** | 52.4 KB |

### 1,000 products

| Measure | ARIA | LiveView, a stream | LiveView, a usual list |
| --- | ---: | ---: | ---: |
| Open the page: bytes to the browser | **15.3 KB** | 176 KB | 129 KB |
| Open the page: processor time | **6.9 ms** | 11.4 ms | 9.9 ms |
| Click in one row: processor time | 860 µs | **60 µs** | 1.1 ms |
| Click in one row: bytes to the browser | 510 B | 291 B | **130 B** |
| Search: processor time | 5.1 ms | 4.7 ms | **3.2 ms** |
| Search: bytes to the browser | **7.8 KB** | 90.8 KB | 54.0 KB |
| Sort: processor time | 8.8 ms | 7.0 ms | **1.7 ms** |
| Sort: bytes to the browser | 17.8 KB | 165 KB | **9.9 KB** |
| Memory of an idle page | 162 KB | **40.8 KB** | 326 KB |
| After a lost connection: bytes to the browser | **626 B** | 165 KB | 118 KB |
| After a lost connection: processor time | **820 µs** | 7.9 ms | 6.1 ms |

### A counter

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Open the page: processor time | **1.1 ms** | **1.0 ms** |
| Click: processor time | 310 µs | **55 µs** |
| Click: bytes to the server | 813 B | **103 B** |
| Click: bytes to the browser | 481 B | **99 B** |
| Memory of an idle page | 133 KB | **39.5 KB** |

### A chat

| Measure | ARIA | LiveView |
| --- | ---: | ---: |
| Open the page: bytes to the browser | **2.2 KB** | 8.2 KB |
| Send a message: processor time | 595 µs | **70 µs** |
| A message for 400 pages: processor time for each page | 155 µs | **22 µs** |
| A message for 400 pages: time until all have it | 37.6 ms | **7.1 ms** |

## What the results tell

**ARIA is better for a visit.** Its script is small, and the page is live earlier. The server makes
each page one time, and not two times. After a lost connection, the page goes on with its state: the
server sends nothing again.

**LiveView is better for the work of the server after that.** A click is a request of HTTP in ARIA,
with its header fields, its cookie, and all plugs of the application. In LiveView, it is a short
message in a WebSocket that is open. The user does not see this difference: a click on a slow network
needs the same time in the two libraries.

**LiveView needs less memory for a small page, and less work for a message to many pages.** The stream
of a page is a response of HTTP, with its own processes.

**A list has a different cost in each form.**

- The page of ARIA is a `for`, and the library finds the changes.
- A usual list in LiveView has the same form. A click needs as much work as in ARIA, and the page needs
  two times the memory. A sort is much better there: the browser moves its rows, and the server sends
  only their new sequence. No Web Standard has a command to move an element in a stream of HTML, thus
  ARIA sends the rows again.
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
- Each case runs three times for each library, in turns. The result is the median.
- The memory is the one of the server after 25 seconds with no work, with 200 open pages.
- `browser.js` measures in Chromium through a slow network, `lib/benchmark/slow_network.ex`: 50 ms in
  each direction, and 1.25 MB in a second.

The messages of LiveView have no compression by default. With the setting `compress: true` of its
WebSocket, a click in a row receives 15 B, a search 13.6 KB, and a sort 25.1 KB. The sort then needs
10.5 ms of the processor, and not 7.0 ms. ARIA compresses each event for a browser that can read
Zstandard, such as Chromium and Firefox. A different browser gets these events with no compression: a
sort then receives 425 KB.
