------------------------------ MODULE LivePage ------------------------------
(* One open page of ARIA.Live: the browser, the process of the page on the *)
(* server, and the stream of server-sent events between them.              *)
(*                                                                         *)
(* The content of a page and of its document is the pair of its URL and    *)
(* the version of the data. The process keeps the content that the browser *)
(* shows. A change is a patch from that content to the new one, thus it    *)
(* fits only the page with that content.                                   *)
(*                                                                         *)
(* The rules of the design:                                                *)
(*   * the process joins the channel before it reads the data;             *)
(*   * the process makes a patch only when the stream asks for one. A slow *)
(*     browser gets one patch for many changes, and no queue grows;        *)
(*   * a new connection gives the content that the browser shows, and the  *)
(*     current URL of the browser;                                         *)
(*   * the browser sends its clicks and its URLs one after the other. A    *)
(*     request that finds no process did nothing: the browser sends the    *)
(*     click again, as a form with no script. A request that failed in the *)
(*     process can have done its work: the browser does not send it again. *)
(*                                                                         *)
(* The constant Bug is "none" for the design. Each other value removes one *)
(* rule of the design.                                                     *)
EXTENDS Naturals, Sequences

CONSTANTS
    MaxWrites,  \* the changes of the data by other users
    MaxClicks,  \* the clicks in the browser: each one changes the data
    MaxUrl,     \* the URLs that the browser visits after the first one
    MaxStops,   \* the faults of the process, and the lost connections
    Bug         \* "none", or the name of a rule to remove

VARIABLES
    data,     \* the version of the data
    writes,   \* the number of the changes by other users
    url,      \* the URL of the browser
    shown,    \* the content that the browser shows
    todo,     \* the requests that the browser must send, in their sequence
    flight,   \* the state of the first request: "no", "sent", or its answer
    clicks,   \* the number of the clicks
    done,     \* done[i] is the number of times that click i did its work
    proc,     \* the process: "none", "start" (not in the channel), or "run"
    at,       \* the URL in the state of the process
    base,     \* the content that the process sent last
    changed,  \* the process has a change to send
    asked,    \* the stream asked for a chunk
    box,      \* the mailbox of the process
    chunk,    \* the patches in the stream that the browser did not take
    stops     \* the number of the faults and of the lost connections

vars == <<data, writes, url, shown, todo, flight, clicks, done, proc, at, base,
          changed, asked, box, chunk, stops>>

browser == <<url, shown, todo, flight, clicks>>
process == <<proc, at, base, changed, asked, box, chunk>>

Clicks == 1..MaxClicks
Message == <<"message", 0>>
Content(u, d) == <<u, d>>

Init ==
    /\ data = 0 /\ writes = 0 /\ url = 0 /\ shown = Content(0, 0)
    /\ todo = <<>> /\ flight = "no" /\ clicks = 0
    /\ done = [i \in Clicks |-> 0]
    /\ proc = "none" /\ at = 0 /\ base = Content(0, 0)
    /\ changed = FALSE /\ asked = FALSE /\ box = <<>> /\ chunk = <<>>
    /\ stops = 0

\* The channel gives a message to a process that joined it.
Told(b) == IF proc = "run" THEN Append(b, Message) ELSE b

-----------------------------------------------------------------------------
\* The users

\* A different user changes the data.
Write ==
    /\ writes < MaxWrites
    /\ writes' = writes + 1 /\ data' = data + 1 /\ box' = Told(box)
    /\ UNCHANGED <<browser, done, proc, at, base, changed, asked, chunk, stops>>

Click ==
    /\ clicks < MaxClicks
    /\ clicks' = clicks + 1 /\ todo' = Append(todo, <<"click", clicks + 1>>)
    /\ UNCHANGED <<data, writes, url, shown, flight, done, process, stops>>

\* A link, a key of a search, or the button Back.
Visit ==
    /\ url < MaxUrl
    /\ url' = url + 1
    /\ todo' = IF Bug = "any_sequence" /\ flight = "no"
               THEN <<<<"show", url + 1>>>> \o todo
               ELSE Append(todo, <<"show", url + 1>>)
    /\ UNCHANGED <<data, writes, shown, flight, clicks, done, process, stops>>

-----------------------------------------------------------------------------
\* The browser

\* A new stream of events. It tells the content that the browser shows.
Connect ==
    /\ proc = "none"
    /\ at' = IF Bug = "first_url" THEN 0 ELSE url
    /\ box' = <<>> /\ asked' = FALSE
    /\ IF Bug = "join_late"
       THEN /\ proc' = "start" /\ changed' = FALSE
            /\ base' = Content(url, data)
            /\ chunk' = IF base' = shown THEN <<>> ELSE <<<<shown, base'>>>>
       ELSE /\ proc' = "run" /\ changed' = TRUE
            /\ base' = IF Bug = "no_version" THEN Content(at', data) ELSE shown
            /\ chunk' = <<>>
    /\ UNCHANGED <<data, writes, browser, done, stops>>

Send ==
    /\ todo # <<>> /\ flight = "no"
    /\ IF proc = "run"
       THEN flight' = "sent" /\ box' = Append(box, Head(todo))
       ELSE flight' = "gone" /\ UNCHANGED box
    /\ UNCHANGED <<data, writes, url, shown, todo, clicks, done, proc, at, base,
                   changed, asked, chunk, stops>>

\* The answer of the first request. A click that found no process goes as a form
\* with no script. A new connection gives the URL, thus a "show" does not go again.
Answer ==
    /\ flight \in {"ok", "failed", "gone"}
    /\ flight' = "no"
    /\ LET click == Head(todo)[1] = "click"
           again == click /\ (flight = "gone" \/ (flight = "failed" /\ Bug = "always_again"))
       IN /\ done' = IF again THEN [done EXCEPT ![Head(todo)[2]] = @ + 1] ELSE done
          /\ data' = IF again THEN data + 1 ELSE data
          /\ box' = IF again THEN Told(box) ELSE box
    /\ todo' = Tail(todo)
    /\ UNCHANGED <<writes, url, shown, clicks, proc, at, base, changed, asked, chunk,
                   stops>>

\* The stream asks for the next chunk when the browser took the last one.
Ask ==
    /\ proc = "run" /\ ~asked /\ chunk = <<>>
    /\ asked' = TRUE
    /\ UNCHANGED <<data, writes, browser, done, proc, at, base, changed, box, chunk, stops>>

Apply ==
    /\ chunk # <<>>
    /\ shown' = Head(chunk)[2] /\ chunk' = Tail(chunk)
    /\ UNCHANGED <<data, writes, url, todo, flight, clicks, done, proc, at, base, changed,
                   asked, box, stops>>

-----------------------------------------------------------------------------
\* The process

Join ==
    /\ proc = "start" /\ proc' = "run"
    /\ UNCHANGED <<data, writes, browser, done, at, base, changed, asked, box, chunk, stops>>

HandleMessage ==
    /\ proc = "run" /\ box # <<>> /\ Head(box) = Message
    /\ box' = Tail(box)
    /\ changed' = IF Bug = "forgets" /\ ~asked THEN changed ELSE TRUE
    /\ UNCHANGED <<data, writes, browser, done, proc, at, base, asked, chunk, stops>>

HandleClick ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "click"
    /\ done' = [done EXCEPT ![Head(box)[2]] = @ + 1]
    /\ data' = data + 1 /\ box' = Append(Tail(box), Message)
    /\ changed' = TRUE /\ flight' = "ok"
    /\ UNCHANGED <<writes, url, shown, todo, clicks, proc, at, base, asked, chunk, stops>>

HandleShow ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "show"
    /\ at' = Head(box)[2] /\ box' = Tail(box) /\ changed' = TRUE /\ flight' = "ok"
    /\ UNCHANGED <<data, writes, url, shown, todo, clicks, done, proc, base, asked, chunk,
                   stops>>

\* The process makes the page again, and sends what is different.
Flush ==
    /\ proc = "run" /\ changed /\ (asked \/ Bug = "not_asked")
    /\ changed' = FALSE /\ base' = Content(at, data)
    /\ IF base' = base
       THEN UNCHANGED <<asked, chunk>>
       ELSE asked' = FALSE /\ chunk' = Append(chunk, <<base, base'>>)
    /\ UNCHANGED <<data, writes, browser, done, proc, at, box, stops>>

Gone ==
    /\ proc' = "none" /\ box' = <<>> /\ chunk' = <<>> /\ changed' = FALSE
    /\ asked' = FALSE /\ stops' = stops + 1

\* A fault in the work of a click, before the change of the data or after it.
FaultBefore ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "click" /\ stops < MaxStops
    /\ flight' = "failed" /\ Gone
    /\ UNCHANGED <<data, writes, url, shown, todo, clicks, done, at, base>>

FaultAfter ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "click" /\ stops < MaxStops
    /\ data' = data + 1 /\ done' = [done EXCEPT ![Head(box)[2]] = @ + 1]
    /\ flight' = "failed" /\ Gone
    /\ UNCHANGED <<writes, url, shown, todo, clicks, at, base>>

\* A lost connection. A request in the mailbox did not do its work.
Lose ==
    /\ proc = "run" /\ stops < MaxStops
    /\ flight' = IF flight = "sent" THEN "gone" ELSE flight
    /\ Gone
    /\ UNCHANGED <<data, writes, url, shown, todo, clicks, done, at, base>>

-----------------------------------------------------------------------------
Steps ==
    Connect \/ Send \/ Answer \/ Ask \/ Apply \/ Join \/ HandleMessage \/ HandleClick
        \/ HandleShow \/ Flush

Next ==
    Write \/ Click \/ Visit \/ Steps \/ FaultBefore \/ FaultAfter \/ Lose \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars /\ WF_vars(Steps)

-----------------------------------------------------------------------------
\* Properties

TypeOK ==
    /\ proc \in {"none", "start", "run"}
    /\ flight \in {"no", "sent", "ok", "failed", "gone"}
    /\ changed \in BOOLEAN /\ asked \in BOOLEAN
    /\ url \in 0..MaxUrl /\ at \in 0..MaxUrl

\* A patch fits the page that the browser shows.
PatchFits == chunk # <<>> => Head(chunk)[1] = shown

\* A slow browser makes no queue on the server.
OneChunk == Len(chunk) <= 1

\* A click does its work at most one time.
AtMostOnce == \A i \in Clicks : done[i] <= 1

\* When nothing is left to do, the browser shows the current page.
RestIsCurrent ==
    (/\ proc = "run" /\ box = <<>> /\ chunk = <<>> /\ ~changed /\ todo = <<>>)
        => shown = Content(url, data)

\* The browser shows the current page at the end, also after faults.
EndsCurrent == <>[](shown = Content(url, data) /\ todo = <<>>)
=============================================================================
