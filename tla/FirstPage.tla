----------------------------- MODULE FirstPage -----------------------------
\* The first HTML of a page with values that come later.
\*
\* The browser shows the HTML at once. Each late value comes in the same response, as a
\* `<template for>` at its end. Thus a browser with no script gets all the values. When the
\* script starts, it opens the stream of events. The process then ends the HTML, and sends
\* the other values as events.
\*
\* The HTML and the events are two connections. An event can come before the last part of the
\* HTML: the script applies it only after the browser parsed all the HTML.
\*
\* The content of the page is the number of the values that it has. A patch is a pair: the
\* content before it, and the content after it.
EXTENDS Naturals, Sequences

CONSTANTS
    Values,     \* the number of the late values
    MaxCuts,    \* the number of connections for the HTML that the network can lose
    Bug

VARIABLES
    came,       \* the values that the process has
    sent,       \* the content that the process sent last
    proc,       \* "html": the HTML is open, "wait": no stream, "events": the stream of events
    timed,      \* the process ended the HTML before the last value, after a long time
    html,       \* the parts of the HTML on their way
    shown,      \* the content that the browser shows
    parsed,     \* the browser parsed all the HTML, or the part before a cut
    script,     \* "no", "asked": the script asks for the stream, "open", "ready"
    told,       \* the version of the page in the request of the script
    says,       \* the version in the first event
    events,     \* the events on their way
    cuts, loads

process == <<came, sent, proc, timed>>
browser == <<shown, parsed, script, told, says>>
faults == <<cuts, loads>>
vars == <<process, html, browser, events, faults>>

End == <<"end">>

Start ==
    /\ came = 0 /\ sent = 0 /\ proc = "html" /\ timed = FALSE /\ html = <<>>
    /\ shown = 0 /\ parsed = FALSE /\ script = "no" /\ told = 0 /\ says = 0 /\ events = <<>>

Init == Start /\ cuts = 0 /\ loads = 0

-----------------------------------------------------------------------------
\* The process

Come ==
    /\ came < Values
    /\ came' = came + 1
    /\ UNCHANGED <<sent, proc, timed, html, browser, events, faults>>

SendHtml ==
    /\ proc = "html" /\ sent # came
    /\ html' = (IF parsed THEN html ELSE Append(html, <<sent, came>>)) /\ sent' = came
    /\ UNCHANGED <<came, proc, timed, browser, events, faults>>

\* The HTML ends after the last value.
EndHtml ==
    /\ proc = "html" /\ sent = came /\ (came = Values \/ Bug = "ends_early")
    /\ proc' = "wait" /\ html' = (IF parsed THEN html ELSE Append(html, End))
    /\ UNCHANGED <<came, sent, timed, browser, events, faults>>

Timeout ==
    /\ proc = "html" /\ came < Values
    /\ proc' = "wait" /\ timed' = TRUE /\ html' = (IF parsed THEN html ELSE Append(html, End))
    /\ UNCHANGED <<came, sent, browser, events, faults>>

\* The process gets the end of the connection that the network lost.
StreamEnd ==
    /\ proc = "html" /\ parsed
    /\ proc' = "wait"
    /\ UNCHANGED <<came, sent, timed, html, browser, events, faults>>

\* The process knows what it sent in the HTML. The version of the script can be an older one:
\* the browser can have a part of the HTML that it did not parse.
Connect ==
    /\ script = "asked"
    /\ script' = "open" /\ proc' = (IF Bug = "stays_open" /\ proc = "html" THEN "both" ELSE "events")
    /\ html' = IF proc = "html" /\ ~parsed /\ Bug # "stays_open" THEN Append(html, End) ELSE html
    /\ sent' = (IF Bug = "told" THEN told ELSE sent) /\ says' = sent'
    /\ UNCHANGED <<came, timed, shown, parsed, told, events, faults>>

SendEvent ==
    /\ proc \in {"events", "both"} /\ sent # came
    /\ events' = Append(events, <<sent, came>>) /\ sent' = came
    /\ UNCHANGED <<came, proc, timed, html, browser, faults>>

-----------------------------------------------------------------------------
\* The browser

Parse ==
    /\ html # <<>>
    /\ html' = Tail(html)
    /\ IF Head(html) = End
       THEN parsed' = TRUE /\ UNCHANGED shown
       ELSE shown' = Head(html)[2] /\ UNCHANGED parsed
    /\ UNCHANGED <<process, script, told, says, events, faults>>

\* The network loses the connection of the HTML: the browser shows the part that it has.
Cut ==
    /\ ~parsed /\ cuts < MaxCuts
    /\ cuts' = cuts + 1 /\ parsed' = TRUE /\ html' = <<>>
    /\ UNCHANGED <<process, shown, script, told, says, events, loads>>

Script ==
    /\ script = "no"
    /\ script' = "asked" /\ told' = shown
    /\ UNCHANGED <<process, html, shown, parsed, says, events, faults>>

\* After the last part of the HTML, the script makes sure that no part is missing.
Ready ==
    /\ script = "open" /\ (parsed \/ Bug = "no_gate")
    /\ (shown = says \/ Bug \in {"no_check", "no_gate"})
    /\ script' = "ready"
    /\ UNCHANGED <<process, html, shown, parsed, told, says, events, faults>>

Reload ==
    /\ script = "open" /\ parsed /\ shown # says /\ Bug \notin {"no_check", "no_gate"}
    /\ loads' = loads + 1 /\ UNCHANGED cuts
    /\ came' = 0 /\ sent' = 0 /\ proc' = "html" /\ timed' = FALSE /\ html' = <<>>
    /\ shown' = 0 /\ parsed' = FALSE /\ script' = "no" /\ told' = 0 /\ says' = 0 /\ events' = <<>>

Apply ==
    /\ script = "ready" /\ events # <<>>
    /\ shown' = Head(events)[2] /\ events' = Tail(events)
    /\ UNCHANGED <<process, html, parsed, script, told, says, faults>>

-----------------------------------------------------------------------------
Steps ==
    Come \/ SendHtml \/ EndHtml \/ StreamEnd \/ Connect \/ SendEvent \/ Parse \/ Ready \/ Reload \/ Apply

Next == Steps \/ Timeout \/ Cut \/ Script \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars /\ WF_vars(Steps)

-----------------------------------------------------------------------------
\* Properties

TypeOK ==
    /\ came \in 0..Values /\ sent \in 0..Values /\ shown \in 0..Values
    /\ proc \in {"html", "wait", "events", "both"}
    /\ script \in {"no", "asked", "open", "ready"}

\* A patch fits the page that the browser shows.
PatchFits ==
    /\ (html # <<>> /\ Head(html) # End) => Head(html)[1] = shown
    /\ (script = "ready" /\ events # <<>>) => Head(events)[1] = shown

\* A browser with no script gets all the values, when the HTML is complete.
CompleteWithNoScript ==
    (parsed /\ script = "no" /\ cuts = 0 /\ ~timed) => shown = Values

\* The page loads again only when the network lost a part of it.
LoadsOnlyAfterCut == loads <= cuts

\* With the script, the browser shows all the values at the end.
EndsCurrent == <>[](script = "no" \/ (script = "ready" /\ shown = Values))
=============================================================================
