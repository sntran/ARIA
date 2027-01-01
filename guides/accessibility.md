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

The parts of a page have names too: one `<main>`, a `<title>` for each view, one `<h1>`, and
`<html lang>`.

## Tell about a change

A screen reader reads a change only when it is in a live region:

| The change | The element |
| --- | --- |
| The result of the form or of the click | `<output>` |
| A message about the state of the page | An element with `role="status"` |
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

Do not make a live region of a full page, or of a value that changes each second: the screen
reader then never stops.

## Tell the user to wait

A network can be slow, or go away. The script marks the two cases, and your CSS shows them:

| The case | The mark |
| --- | --- |
| The request of a button needs more than 300 ms | `aria-busy="true"` on the button, until the answer |
| The page has no connection for more than 2 seconds | The attribute `connecting` on `<aria-live>`, until the page is live again |

A fast request and a short loss of the connection have no mark, thus nothing flashes. Put one
element for the messages in `c:ARIA.Live.document/2`, outside of the page:

```elixir
~HTML"""
<body>
  <p role="status">
    <span class="busy">Please wait.</span>
    <span class="connecting">The connection is lost. The page connects again.</span>
  </p>
  <main>{{page}}</main>
</body>
"""
```

```css
.busy, .connecting { display: none }
:root:has(button[aria-busy="true"]) .busy { display: inline }
:root:has(aria-live[connecting]) .connecting { display: inline }

button[aria-busy="true"] { cursor: progress; opacity: .7 }
```

The element is always there, and only its text comes and goes: a screen reader then reads the
text. The attribute `aria-busy` alone is not sufficient, because many screen readers tell
nothing about it.

  * The mark is on the button, and not on the form. A screen reader can hide the content of a
    busy element, and can ignore a live region in it: the user would not get the result of an
    `<output>` in the form. Do not put `aria-busy` on a full page for the same reason.
  * A form needs a button, also when the user sends it with the key Enter: the mark is then on
    that button.
  * A click with no connection is not lost. Its button is busy, and the request goes when the
    page is live again.
  * Do not disable the button while the user waits: a disabled button loses the focus.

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

## The standards

  * [ARIA in HTML](https://www.w3.org/TR/html-aria/) tells the role of each element, and the roles
    that it can get.
  * The [ARIA Authoring Practices Guide](https://www.w3.org/WAI/ARIA/apg/) has the keys and the roles
    of the parts that HTML does not have, such as tabs.
  * The [Web Content Accessibility Guidelines](https://www.w3.org/TR/WCAG22/) are the criteria that
    many laws use.
  * The criterion [Status Messages](https://www.w3.org/TR/WCAG22/#status-messages) asks that a
    screen reader gets the messages about waiting, and about the result of an action.
  * The attribute [`aria-busy`](https://www.w3.org/TR/wai-aria-1.2/#aria-busy) tells that the page
    changes an element.
