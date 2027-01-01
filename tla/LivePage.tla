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
(*   * the process that makes the first HTML waits for the stream of the   *)
(*     browser. It joined the channel before it read the data;             *)
(*   * the process makes a patch only when the stream asks for one. A slow *)
(*     browser gets one patch for many changes, and no queue grows;        *)
(*   * after a lost connection, the browser comes back to its process, and *)
(*     tells the content that it shows: the last patch can be lost. With   *)
(*     no process, a new one gets the current URL of the browser;          *)
(*   * the process does not use the signals of a stream before the current *)
(*     one;                                                                *)
(*   * a process with no stream stops after a time;                        *)
(*   * the browser sends its clicks and its URLs one after the other. A    *)
(*     request that finds no process did nothing: the browser sends the    *)
(*     click again, as a form with no script. A request that failed in the *)
(*     process can have done its work: the browser does not send it again; *)
(*   * a browser that closes the page stops the process, but only when no  *)
(*     request is on its way.                                              *)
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
    conn,     \* the browser has a stream
    left,     \* the browser closed the page
    done,     \* done[i] is the number of times that click i did its work
    proc,     \* the process: "none", "start" (not in the channel), or "run"
    at,       \* the URL in the state of the process
    base,     \* the content that the process sent last
    changed,  \* the process has a change to send
    asked,    \* the stream asked for a chunk
    has,      \* the process has a stream, which can be lost
    old,      \* the end of a stream before the current one is on its way
    box,      \* the mailbox of the process
    chunk,    \* the patches in the stream that the browser did not take
    stops     \* the number of the faults and of the lost connections

vars == <<data, writes, url, shown, todo, flight, clicks, conn, left, done, proc, at, base,
          changed, asked, has, old, box, chunk, stops>>

users == <<data, writes, clicks, done>>
browser == <<url, shown, todo, flight, conn, left>>
process == <<proc, at, base, changed, asked, has, old, box, chunk>>

Clicks == 1..MaxClicks
Message == <<"message", 0>>
Close == <<"close", 0>>
Content(u, d) == <<u, d>>

\* The process made the HTML, and waits for the stream of the browser.
Init ==
    /\ data = 0 /\ writes = 0 /\ clicks = 0 /\ done = [i \in Clicks |-> 0]
    /\ url = 0 /\ shown = Content(0, 0) /\ todo = <<>> /\ flight = "no"
    /\ conn = FALSE /\ left = FALSE
    /\ proc = (IF Bug = "join_late" THEN "start" ELSE "run")
    /\ at = 0 /\ base = Content(0, 0) /\ changed = FALSE /\ asked = FALSE
    /\ has = FALSE /\ old = FALSE /\ box = <<>> /\ chunk = <<>>
    /\ stops = 0

\* The channel gives a message to a process that joined it.
Told(b) == IF proc = "run" THEN Append(b, Message) ELSE b

-----------------------------------------------------------------------------
\* The users

\* A different user changes the data.
Write ==
    /\ writes < MaxWrites
    /\ writes' = writes + 1 /\ data' = data + 1 /\ box' = Told(box)
    /\ UNCHANGED <<clicks, done, browser, proc, at, base, changed, asked, has, old, chunk, stops>>

Click ==
    /\ clicks < MaxClicks /\ ~left
    /\ clicks' = clicks + 1 /\ todo' = Append(todo, <<"click", clicks + 1>>)
    /\ UNCHANGED <<data, writes, done, url, shown, flight, conn, left, process, stops>>

\* A link, a key of a search, or the button Back.
Visit ==
    /\ url < MaxUrl /\ ~left
    /\ url' = url + 1
    /\ todo' = IF Bug = "any_sequence" /\ flight = "no"
               THEN <<<<"show", url + 1>>>> \o todo
               ELSE Append(todo, <<"show", url + 1>>)
    /\ UNCHANGED <<users, shown, flight, conn, left, process, stops>>

\* The browser closes the page, or goes to a different one. It tells the process, which
\* then stops. A request on its way could come after that message: then the browser does
\* not tell it, and the process stops as after a lost connection.
Leave ==
    /\ ~left /\ left' = TRUE /\ conn' = FALSE /\ chunk' = <<>> /\ todo' = <<>> /\ flight' = "no"
    /\ box' = IF proc = "none" THEN box
              ELSE IF Bug = "close_early" THEN <<Close>> \o box
              ELSE IF todo = <<>> THEN Append(box, Close)
              ELSE box
    /\ UNCHANGED <<users, url, shown, proc, at, base, changed, asked, has, old, stops>>

-----------------------------------------------------------------------------
\* The browser

\* A stream of events from the process of the page. The browser tells the content that it
\* shows. The process can have a stream that is lost: the new one replaces it.
Connect ==
    /\ ~conn /\ ~left /\ proc # "none"
    /\ conn' = TRUE /\ has' = TRUE /\ old' = (old \/ has) /\ asked' = FALSE /\ chunk' = <<>>
    /\ base' = IF Bug = "no_version" THEN base ELSE shown
    /\ changed' = (changed \/ base' # base)
    /\ UNCHANGED <<users, url, shown, todo, flight, left, proc, at, box, stops>>

\* The process went away: a new one makes the page of the current URL.
New ==
    /\ ~conn /\ ~left /\ proc = "none"
    /\ conn' = TRUE /\ has' = TRUE /\ old' = FALSE /\ asked' = FALSE /\ chunk' = <<>>
    /\ proc' = "run" /\ box' = <<>> /\ changed' = TRUE
    /\ at' = IF Bug = "first_url" THEN 0 ELSE url
    /\ base' = shown
    /\ UNCHANGED <<users, url, shown, todo, flight, left, stops>>

Send ==
    /\ todo # <<>> /\ flight = "no"
    /\ IF proc = "run"
       THEN flight' = "sent" /\ box' = Append(box, Head(todo))
       ELSE flight' = "gone" /\ UNCHANGED box
    /\ UNCHANGED <<users, url, shown, todo, conn, left, proc, at, base, changed, asked, has,
                   old, chunk, stops>>

\* The answer of a click. A click that found no process goes as a form with no script.
AnswerClick ==
    /\ flight \in {"ok", "failed", "gone"} /\ Head(todo)[1] = "click"
    /\ flight' = "no" /\ todo' = Tail(todo)
    /\ LET again == flight = "gone" \/ (flight = "failed" /\ Bug = "always_again")
       IN /\ done' = IF again THEN [done EXCEPT ![Head(todo)[2]] = @ + 1] ELSE done
          /\ data' = IF again THEN data + 1 ELSE data
          /\ box' = IF again THEN Told(box) ELSE box
    /\ UNCHANGED <<writes, clicks, url, shown, conn, left, proc, at, base, changed, asked, has,
                   old, chunk, stops>>

AnswerShow ==
    /\ flight = "ok" /\ Head(todo)[1] = "show"
    /\ flight' = "no" /\ todo' = Tail(todo)
    /\ UNCHANGED <<users, url, shown, conn, left, process, stops>>

\* A link that did not change the page loads it: the page has a new process.
Load ==
    /\ flight \in {"failed", "gone"} /\ Head(todo)[1] = "show"
    /\ flight' = "no" /\ todo' = <<>> /\ shown' = Content(url, data) /\ conn' = FALSE
    /\ proc' = "run" /\ at' = url /\ base' = shown' /\ changed' = FALSE /\ asked' = FALSE
    /\ has' = FALSE /\ old' = FALSE /\ box' = <<>> /\ chunk' = <<>>
    /\ UNCHANGED <<users, url, left, stops>>

\* The stream asks for the next chunk when the browser took the last one.
Ask ==
    /\ proc = "run" /\ conn /\ has /\ ~asked /\ chunk = <<>>
    /\ asked' = TRUE
    /\ UNCHANGED <<users, browser, proc, at, base, changed, has, old, box, chunk, stops>>

Apply ==
    /\ conn /\ chunk # <<>>
    /\ shown' = Head(chunk)[2] /\ chunk' = Tail(chunk)
    /\ UNCHANGED <<users, url, todo, flight, conn, left, proc, at, base, changed, asked, has,
                   old, box, stops>>

-----------------------------------------------------------------------------
\* The process

\* The answer goes to the browser only when it waits for it.
Answered == IF flight = "sent" /\ Head(todo) = Head(box) THEN "ok" ELSE flight

Join ==
    /\ proc = "start" /\ proc' = "run"
    /\ UNCHANGED <<users, browser, at, base, changed, asked, has, old, box, chunk, stops>>

HandleMessage ==
    /\ proc = "run" /\ box # <<>> /\ Head(box) = Message
    /\ box' = Tail(box)
    /\ changed' = IF Bug = "forgets" /\ ~asked THEN changed ELSE TRUE
    /\ UNCHANGED <<users, browser, proc, at, base, asked, has, old, chunk, stops>>

HandleClick ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "click"
    /\ done' = [done EXCEPT ![Head(box)[2]] = @ + 1]
    /\ data' = data + 1 /\ box' = Append(Tail(box), Message)
    /\ changed' = TRUE /\ flight' = Answered
    /\ UNCHANGED <<writes, clicks, url, shown, todo, conn, left, proc, at, base, asked, has, old,
                   chunk, stops>>

HandleShow ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "show"
    /\ at' = Head(box)[2] /\ box' = Tail(box) /\ changed' = TRUE /\ flight' = Answered
    /\ UNCHANGED <<users, url, shown, todo, conn, left, proc, base, asked, has, old, chunk, stops>>

\* The process makes the page again, and sends what is different. A lost stream takes the
\* patch, but the browser does not get it.
Flush ==
    /\ proc = "run" /\ has /\ changed /\ (asked \/ Bug = "not_asked")
    /\ changed' = FALSE /\ base' = Content(at, data)
    /\ IF base' = base
       THEN UNCHANGED <<asked, chunk>>
       ELSE /\ asked' = FALSE
            /\ chunk' = IF conn THEN Append(chunk, <<base, base'>>) ELSE chunk
    /\ UNCHANGED <<users, browser, proc, at, has, old, box, stops>>

\* A comment keeps the connection in use. The stream of a browser asks again at once, but a
\* lost stream does not.
Ping ==
    /\ proc = "run" /\ has /\ ~conn /\ asked
    /\ asked' = FALSE
    /\ UNCHANGED <<users, browser, proc, at, base, changed, has, old, box, chunk, stops>>

\* The process gets the end of its stream, or of a stream before it.
StreamEnd ==
    /\ proc = "run" /\ has /\ ~conn
    /\ has' = FALSE /\ asked' = FALSE
    /\ UNCHANGED <<users, browser, proc, at, base, changed, old, box, chunk, stops>>

OldEnd ==
    /\ proc = "run" /\ old
    /\ old' = FALSE
    /\ IF Bug = "old_end"
       THEN has' = FALSE /\ asked' = FALSE
       ELSE UNCHANGED <<has, asked>>
    /\ UNCHANGED <<users, browser, proc, at, base, changed, box, chunk, stops>>

Gone ==
    /\ proc' = "none" /\ box' = <<>> /\ changed' = FALSE /\ asked' = FALSE
    /\ has' = FALSE /\ old' = FALSE
    /\ UNCHANGED <<at, base>>

HandleClose ==
    /\ proc = "run" /\ box # <<>> /\ Head(box) = Close
    /\ Gone
    /\ UNCHANGED <<users, browser, chunk, stops>>

\* A process with no stream stops after a time. A request in its mailbox did nothing.
Timeout ==
    /\ proc = "run" /\ ~has /\ Bug # "stays"
    /\ Gone
    /\ flight' = IF flight = "sent" THEN "gone" ELSE flight
    /\ UNCHANGED <<users, url, shown, todo, conn, left, chunk, stops>>

\* A fault in the work of a click, before the change of the data or after it. The stream
\* of the browser then ends, and each request in the mailbox fails.
Fault ==
    /\ proc = "run" /\ box # <<>> /\ Head(box)[1] = "click" /\ stops < MaxStops
    /\ stops' = stops + 1 /\ conn' = FALSE /\ chunk' = <<>>
    /\ flight' = IF flight = "sent" THEN "failed" ELSE flight
    /\ Gone
    /\ UNCHANGED <<writes, clicks, url, shown, todo, left>>

FaultBefore == Fault /\ UNCHANGED <<data, done>>

FaultAfter ==
    /\ Fault
    /\ data' = data + 1 /\ done' = [done EXCEPT ![Head(box)[2]] = @ + 1]

\* A lost connection, with the patch in it. The answer of a request can also be lost: the
\* request is then in the mailbox, or it did its work.
Lose ==
    /\ conn /\ stops < MaxStops
    /\ stops' = stops + 1 /\ conn' = FALSE /\ chunk' = <<>>
    /\ UNCHANGED <<users, url, shown, todo, left, proc, at, base, changed, asked, has, old, box>>

LoseStream == Lose /\ UNCHANGED flight

LoseAnswer ==
    /\ flight \in {"sent", "ok"}
    /\ Lose /\ flight' = "failed"

-----------------------------------------------------------------------------
Steps ==
    Connect \/ New \/ Send \/ AnswerClick \/ AnswerShow \/ Load \/ Ask \/ Apply \/ Join
        \/ HandleMessage \/ HandleClick \/ HandleShow \/ HandleClose \/ Flush \/ OldEnd
        \/ (left /\ (StreamEnd \/ Timeout))

Next ==
    Write \/ Click \/ Visit \/ Leave \/ Steps \/ Ping \/ StreamEnd \/ Timeout \/ FaultBefore
        \/ FaultAfter \/ LoseStream \/ LoseAnswer \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars /\ WF_vars(Steps)

-----------------------------------------------------------------------------
\* Properties

TypeOK ==
    /\ proc \in {"none", "start", "run"}
    /\ flight \in {"no", "sent", "ok", "failed", "gone"}
    /\ {changed, asked, has, old, conn, left} \subseteq BOOLEAN
    /\ url \in 0..MaxUrl /\ at \in 0..MaxUrl

\* A patch fits the page that the browser shows.
PatchFits == chunk # <<>> => Head(chunk)[1] = shown

\* A slow browser makes no queue on the server.
OneChunk == Len(chunk) <= 1

\* A click does its work at most one time.
AtMostOnce == \A i \in Clicks : done[i] <= 1

\* When nothing is left to do, the browser shows the current page.
RestIsCurrent ==
    (/\ proc = "run" /\ conn /\ box = <<>> /\ chunk = <<>> /\ ~changed /\ todo = <<>>)
        => shown = Content(url, data)

\* A browser that closes the page stops no work that it sent before.
CloseIsLast ==
    (box # <<>> /\ Head(box) = Close) => \A i \in 1..Len(box) : box[i][1] # "click"

\* The browser shows the current page at the end, also after faults.
EndsCurrent == <>[](left \/ (shown = Content(url, data) /\ todo = <<>>))

\* A closed page leaves no process.
EndsStopped == <>[](left => proc = "none")
=============================================================================
