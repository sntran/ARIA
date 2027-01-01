# Templates of LiveView

A page of `ARIA.Live` can use the templates `~H` of
[Phoenix LiveView](https://hexdocs.pm/phoenix_live_view), and function components with
attributes and slots. The library itself has no dependency on LiveView. Add it to your
application, version 1.1 or later:

```elixir
{:phoenix_live_view, "~> 1.1"}
```

## A page

```elixir
defmodule MyApp.Tasks do
  use ARIA.Live
  use Phoenix.Component

  @impl ARIA.Live
  def init(_context), do: %{tasks: ["Buy tea"]}

  @impl ARIA.Live
  def submit(%{"task" => task}, state), do: %{state | tasks: state.tasks ++ [task]}

  @impl ARIA.Live
  def render(assigns) do
    ~H"""
    <h1>{length(@tasks)} tasks</h1>
    <ul>
      <.task :for={{task, index} <- Enum.with_index(@tasks)} id={"task-#{index}"} text={task} />
    </ul>
    <.form for={%{}} action="" method="post" csrf_token={false}>
      <input name="task" aria-label="Task" required>
      <button>Add</button>
    </.form>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, required: true

  defp task(assigns), do: ~H"<li id={@id}>{@text}</li>"

  @impl ARIA.Live
  def document(_state, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <title>Tasks</title>
      </head>
      <body>{{page}}</body>
    </html>
    """
  end
end
```

The state is the assigns: use a map with atoms as its keys. For a different state, make the
map in `c:ARIA.Live.render/1`: `assigns = %{count: count}`.

The rules for a change are the ones of `ARIA.Template`. The name of an item of `:for` is its
`:key`, or else the `id` of its first element.

The two forms of a template can be in one page. A component of `~H` can be a value of
`~HTML`, and a template of `~HTML` can be a value of `~H`.

## What is different

There is no process of a LiveView, and no script of Phoenix. These parts of a template do
nothing, or need a different form:

| In LiveView | In a page of `ARIA.Live` |
| --- | --- |
| `mount/3`, two times | `c:ARIA.Live.init/1`, one time. There is no `connected?/1` |
| `phx-submit` | `<form method="post">`, and `c:ARIA.Live.submit/2` |
| An empty form after `phx-submit`: a new `id`, or a hook | `{:reset, state}` from `c:ARIA.Live.submit/2` |
| The class `phx-submit-loading` or `phx-click-loading`, and `phx-disable-with` | `aria-busy="true"` on the button of a slow request: see [Accessibility](accessibility.md) |
| `phx-disconnected`, and the class `phx-client-error` | The attribute `connecting` on `<aria-live>` |
| `phx-click` | A button of a form with a `name` and a `value`, or `<button command="--name">` |
| `phx-change` of a search | `<form>` with the method GET: each key changes the URL |
| `JS.show`, `JS.toggle` | `<details>`, `popover`, or `<button command="show-modal">` |
| `<.live_component>` | A function component. A live component raises an error |
| A stream of `stream/3` | `:for` with an `id` for each item |
| `phx-update="ignore"`, `phx-hook` | A custom element: see [Components](components.md) |

`<.link navigate="…">` and `<.link patch="…">` are usual links: they keep the process and
the stream of the page.

Write `csrf_token={false}` in `<.form>`. `ARIA.Live` refuses a form of a different site
with no token.

An input has the text of the user. Write `value={initial(@value)}` when a new value in the
state must not replace this text.
