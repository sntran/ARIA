# Tests

`ARIA.Test` tests a page as a person uses it: with a screen reader, a keyboard, or a mouse.
There is no server and no browser, thus a test needs some milliseconds.

## The first test

This is a test of the page in the README:

```elixir
defmodule MyApp.CounterTest do
  use ExUnit.Case, async: true

  import ARIA.Test

  test "a click adds one" do
    page = open(MyApp.Router, "/counter/41")
    click(page, "button", "Add one")
    assert text(page, "status") == "42"
  end
end
```

`open/3` gets the router, and it sends the same requests as a browser. Thus the test also
checks the route, the session, and the other plugs in front of the page.

## Find an element as a screen reader

A test finds an element by its role and its name. `"button"` is the role of `<button>`, and its
name is the text in it. `ARIA.Test` has a table with the other roles.

This has two results:

- A test does not change when the look of the page changes: it has no class and no selector.
- A control with no name cannot be in a test. A person with a screen reader has the same
  problem, and the test tells it first.

When the page has no such element, the failure shows the ones that are there:

```text
The page /products (status 200) has no button "Add". It has:

  heading "Products"
  searchbox "Search"
  table "Products"
  ...
```

Two elements with the same role and the same name are a fault for the action of a user. Give
each one its own name, or look in only one part of the page:

```elixir
page |> within("region", "To do") |> click("button", "Add")
```

## Forms

`fill/3` gives a value to a field. It finds the field by the text of its `<label>`:

```elixir
fill(page, "Name", "Green tea")
fill(page, "Day", ~D[2026-12-31])
fill(page, "I agree", true)
fill(page, "Kind", "Black")
click(page, "button", "Save")
```

The tool does the checks of a browser. An empty field with the attribute `required` stops the
form, and the test fails with the name of the field. Thus a test finds a form that the user
cannot send.

`enter/2` sends the form with the key Enter. `value/2` is the value of a field: with it, a test
can see that a form is empty after its work.

## Changes that come later

After an action, the test has all the changes of its page. A change from a different process
needs a time: a promise in the state, or a message of a channel. `assert_has/4` and
`refute_has/4` wait for it:

```elixir
ann = open(MyApp.Router, "/chat")
ben = open(MyApp.Router, "/chat")
fill(ann, "Message", "Hello")
click(ann, "button", "Send")
assert_has(ben, "listitem", nil, text: "Hello")
```

## The checks of each page

After each action, the tool looks for faults that make a page impossible for some people: a
field with no label, a picture with no `alt`, or `aria-describedby` with the `id` of an element
that is not there. A fault fails the test, with the element and a correction.

These checks find a part of the faults. The guide [Accessibility](accessibility.md) has the
other steps.

## With no script

A page of `ARIA.Live` also works before its script loads. The same test can check this:

```elixir
for script <- [true, false] do
  test "a click adds one, with script: #{script}" do
    page = open(MyApp.Router, "/counter/41", script: unquote(script))
    click(page, "button", "Add one")
    assert text(page, "status") == "42"
  end
end
```

## A session, and a database

The option `:conn` is the start of each request. It can have a session or assigns:

```elixir
conn = Plug.Test.init_test_session(Plug.Test.conn(:get, "/"), user_id: user.id)
page = open(MyApp.Router, "/", conn: conn)
```

The process of a page has the process of the test in its `$callers`, as a `Task`. Thus the SQL
sandbox of Ecto gives it the connection of the test, and the tests can run at the same time. The
processes of the pages stop before the end of the test.

## A fault in a page

An exception in a callback is an exception in the test, with its place in your code:

```elixir
assert_raise MyApp.NotFound, fn -> open(MyApp.Router, "/products/0") end
```

## An example

`test/aria/shop_test.exs` has the tests of the shop, with and with no script. The board has
tests with two people who change the same ticket: `examples/board/test/board_test.exs`.

## From LiveViewTest

| `Phoenix.LiveViewTest` | `ARIA.Test` |
| --- | --- |
| `{:ok, view, html} = live(conn, "/")` | `page = open(MyApp.Router, "/")` |
| `view \|> element("#add") \|> render_click()` | `click(page, "button", "Add one")` |
| `view \|> form("#f", name: "Tea") \|> render_change()` | `fill(page, "Name", "Tea")` |
| `view \|> form("#f", name: "Tea") \|> render_submit()` | `fill(page, "Name", "Tea")`, then `click(page, "button", "Save")` |
| `file_input(view, "#f", :file, entries)` | `fill(page, "File", file)` |
| `has_element?(view, "#done")` | `assert_has(page, "heading", "Done")` |
| `render_async(view)` | `assert_has/4` waits |
| `assert_patch(view, "/b")` | `assert url(page) == "/b"` |

## The limits

The tool has no CSS, and does not run the scripts of your application. A text that only CSS
hides is there for the tool. Test such a part, the look, and the focus in a true browser.
