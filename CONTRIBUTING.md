# Contributing

The rules of [Web](https://github.com/sntran/web/blob/main/CONTRIBUTING.md) apply also
here. This file tells what is different, and what is most important.

## Writing

Write all text in ASD-STE100 Simplified Technical English: the documents, the comments in
the code, the names, the log text, and the commit messages.

## Web Standards

- Use the parts that a Standard has: a form, a link, an event, an element. A page must
  work with no script where possible.
- Use a proposal only with a fallback for the browsers that do not have it.
- Add no JavaScript library, and no build step. `live.js` is the only script.
- Use an element that keeps its state itself before you write a script: see
  [Components](guides/components.md).
- Follow WAI-ARIA and the
  [ARIA Authoring Practices Guide](https://www.w3.org/WAI/ARIA/apg/).

## The tools

Use [BEAM.com](https://github.com/sntran/BEAM.com) for the development and the tests. It is
one file with Erlang/OTP and Elixir, and CI uses the same file:

```shell
sh beam.com --assimilate
for name in elixir erl iex mix epmd; do ln -s "$PWD/beam.com" ~/.local/bin/$name; done
mix deps.get
mix precommit
```

`mix precommit` formats the code, and runs Credo and all the tests with the coverage.
Each line of `lib/` must run in a test.

## TLA+ specifications

`tla/LivePage.tla` specifies an open page: the browser, its process, the stream, and
the requests.

- Write the specification before or with the code.
- The constant `Bug` has the value `"none"` for the design. Each other value removes one
  rule, and a test in `test/tla/live_page_model_test.exs` makes sure that a property
  finds it.
- `test/tla/live_page_conformance_test.exs` does random operations on the real page and
  on the specification, and compares the two after each step.

## Tests

- Use property tests with StreamData for each rule that applies to many inputs.
- Before you keep a new test, put a known fault in the code for a moment, and make sure
  that the test fails.
- A test must not depend on time. Use a monitor, `:sys.get_state/1`, or
  `ARIA.Test.Poll.until/2`, and not a sleep.
- `ARIA.Test.Patch` is the reference for the steps of the browser.

### Tests in a browser

The tests in `test/browser` and `examples/board/test/browser_test.exs` use a true browser.
The client `ARIA.Test.Browser` is in Elixir, with the standards
[WebDriver BiDi](https://w3c.github.io/webdriver-bidi/) and
[WebDriver](https://w3c.github.io/webdriver/). CI runs them in three browsers:

```shell
BROWSER=chrome mix test --only browser
```

| `BROWSER` | The programs |
| --- | --- |
| `chrome` | Chrome, and `chromedriver` of the same version or of a near one |
| `firefox` | Firefox |
| `webkit` | `WebKitWebDriver` and `MiniBrowser` of WebKitGTK, and `Xvfb` for a computer with no display |

- Find a control by its role and its name, as a screen reader does:
  `click(page, {"button", "Add"})`.
- Wait for a result with `soon(page, expression)`, and for the stream with `connected(page)`.
- A change of `priv/static/live.js` needs a test here. Use the option `:without` to remove a
  part of the browser, such as `"window.navigation"`.
