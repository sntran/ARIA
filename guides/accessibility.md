# Accessibility

ARIA is short for Accessible Rich Internet Applications. A page is accessible when each
person can use it: with a mouse, a keyboard, a screen reader, a voice, or a large text.

Most of this work is in HTML. An element such as `<button>` has its role, its name, its
focus, and its keys, with no script. The library keeps these properties when a page changes.
This guide shows what you do, and what the library does.

## Start with HTML

Use an element of HTML first. Use an attribute such as `role` only when HTML has no element
for the work.

| The user wants to | HTML |
| --- | --- |
| Change something | A `<button>` in `<form method="post">`, and `submit/2` |
| Go to a different page or view | `<a href>`, and `init/1` |
| Search or filter | `<search>` with `<form>` and `<input type="search">`, and `init/1` |
| Compare data | `<table>` with `<caption>`, and `<th scope="col">` and `<th scope="row">` |
| Answer a question first | `<dialog>`, `command="show-modal"`, and `commandfor` |
| Open a menu or more options | `popover` and `popovertarget` |
| Show or hide a text | `<details>` and `<summary>` |

Each of these operates with the keyboard, and needs no script. A `<div>` with a click
handler does not get the focus, has no role, and does nothing before the script starts.

## Give each control a name

A `<label>` gives the name of a field, and a click on it goes to the field. A `placeholder`
is not a name: it goes away when the user types.

In a list, the same button is in each row. A person who uses a screen reader can hear only
the buttons, thus the name of a button tells its row too:

```elixir
defp row(product) do
  ~HTML"""
  <tr id="product-{{product.id}}">
    <th scope="row">{{product.name}}</th>
    <td>{{product.stock}}</td>
    <td><button name="more" value="{{product.id}}" aria-label="Add one {{product.name}}">+</button></td>
  </tr>
  """
end
```

A template with a control that has no name gives a warning when it compiles: see "Warnings" in
`ARIA.Template`.

The parts of a page have names too: one `<main>`, a `<title>` for each view, one `<h1>`, and
`<html lang>`.

## Tell about a change

A screen reader reads a change only when it is in a live region:

| The change | The element |
| --- | --- |
| The result of the form or of the click | `<output>` |
| A message about the state of the page, or the number of results of a live search | An element with `role="status"` |
| A new item at the end of a list, such as in a chat | `<div role="log">` with the list in it |
| An error that the user must know at once | An element with `role="alert"` |

The library sends only the value that is different, and the element around it stays. Thus the
screen reader reads only the new text. Three rules make this work:

  * The live region is in the page before the change. Put the condition in the element, not
    around it: `<output>{{state.error}}</output>`.
  * A list has an `id` on each item. A new message is then one new item, and the other ones
    stay.
  * `role="log"` is not for `<ol>` or `<ul>`: this role would remove the list. Put the list in
    an element with the role.

```elixir
~HTML"""
<h2 id="chat">Chat</h2>
<div role="log" aria-labelledby="chat">
  <ol>{{for message <- messages, do: message(message)}}</ol>
</div>
"""
```

A key in a live search changes the URL, but it does not load a page. Thus a screen reader gets
only the text of the live region, and not the title of the page for each key.

Do not make a live region of a full page, or of a value that changes each second: the screen
reader then never stops.

## Tell the user to wait

**A slow network.** You write nothing for this. When the answer to a form or to a
live search needs more than 1 second, the script tells it to the browser with the
[Navigation API](https://html.spec.whatwg.org/multipage/nav-history-apis.html#navigation-api).
The browser can then show that the page loads, and tell it to a screen reader, as for a link.
Chrome shows its sign in the tab, and the button Stop. Our tests with Firefox and WebKitGTK
showed no sign.

A click with no connection is not lost. The browser connects again by itself, and then the
click goes to the server.

**Long work on the server.** Start the work in a different process, and show it from the state
of the page. Then each browser shows it, and the page works during that time:

```elixir
def render(%{import: :runs} = state) do
  ~HTML"""
  <p role="status">The import runs.</p>
  <progress aria-label="Import" max="100" value="{{state.percent}}"></progress>
  """
end
```

**Slow data.** A promise in the state shows the page at once: see "Slow data" in `ARIA.Live`. Tell
in the place of the data that it comes, and tell in a live region that it came. A region with
the size of the data keeps the other parts of the page at their positions:

```elixir
defp reviews(%Promise{}), do: ~HTML|<p role="status">The reviews come soon.</p>|

defp reviews(reviews) do
  ~HTML"""
  <p role="status">{{length(reviews)}} reviews</p>
  <ul>{{for review <- reviews, do: review(review)}}</ul>
  """
end
```

**A region that is not ready.** The attribute `aria-busy` is for the element that changes, for
example a table that gets its rows: `<table aria-busy="{{state.loads}}">`. Do not write it on
the button that starts the change, or around a message: a screen reader can hide the content
of a busy element.

Do not disable a button while the user waits: a disabled button loses the focus.

## The focus

The focus is the place of a person who uses a keyboard. The script keeps it:

  * After a change, the focus stays on its element, and a field keeps its text.
  * When the change removes that element, the focus goes to the new element with the same
    `id`. If there is none, it goes to the first control of the nearest parent with an `id`.
    Give an `id` to each item of a list, and to a form that comes and goes.
  * After a link, the browser puts the focus and the scroll position at the start of the page,
    as for a new page, and the page has its new title. To put the focus in a field, give it
    the attribute `autofocus`.
  * A search keeps the focus in its field.
  * A `<dialog>` keeps the focus in it, and gives it back to its button at the end. Use a
    `<button command="close">` with `autofocus` for the safe answer.

Do not remove the line around the element with the focus. To change it, use `:focus-visible`.

## With no script

The script can come late, or not at all: a slow network, an old browser, or a fault in a
different script. The same forms and links then go to the same page: the browser sends the
form, and `submit/2` does its work. There is no second page to write. Do not use a button
outside of a form for a necessary action.

## The wishes of the user

The operating system knows if the user wants dark colors, more contrast, or less motion. CSS
gives these values:

```css
:root { color-scheme: light dark }

@media (prefers-reduced-motion: no-preference) {
  .card { transition: translate .2s }
}
```

Do not use only a color to tell something: add a text or a shape. Text needs a contrast of
4.5 to 1. Use `rem` for the sizes of text, thus the page follows the size that the user
selected.

## Check a page

  1. Use the page with only the keyboard: Tab, Shift+Tab, Enter, Space, and Escape. Can you do
     each action, and can you always see the focus?
  2. Open the page with no script. Do the forms and the links do their work?
  3. Make the text two times larger. Can you read all of it?
  4. Use a screen reader: VoiceOver is in macOS and iOS, TalkBack is in Android, Narrator is in
     Windows, and [NVDA](https://www.nvaccess.org) is free. Do one action, and listen to the
     change.
  5. Run a checker, such as [axe](https://github.com/dequelabs/axe-core). It finds a missing name, a
     bad contrast, or a wrong role. It cannot tell if a name is good: the steps before this
     one find that.

The examples of this library pass the checks of axe.

A test with `ARIA.Test` finds each element by its role and its name. Thus it finds a missing name
after each change of your code: see the guide [Tests](testing.md).

## The standards

  * [ARIA in HTML](https://www.w3.org/TR/html-aria/) tells the role of each element, and the roles
    that it can get.
  * The [ARIA Authoring Practices Guide](https://www.w3.org/WAI/ARIA/apg/) has the keys and the roles
    of the parts that HTML does not have, such as tabs.
  * The [Web Content Accessibility Guidelines](https://www.w3.org/TR/WCAG22/) are the criteria that
    many laws use.
  * The criterion [Status Messages](https://www.w3.org/TR/WCAG22/#status-messages) asks that a
    screen reader gets the messages about waiting, and about the result of an action.
  * The attribute [`aria-busy`](https://www.w3.org/TR/wai-aria-1.2/#aria-busy) tells that an
    element changes.
