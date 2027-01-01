defmodule ARIA.Test.Components do
  @moduledoc false
  use Phoenix.Component

  attr(:class, :any, default: nil)
  attr(:rest, :global, include: ~w(name value disabled))
  slot(:inner_block, required: true)

  def button(assigns),
    do: ~H|<button class={["button", @class]} {@rest}>{render_slot(@inner_block)}</button>|

  def pair(assigns), do: ~H|<b class={@a}>{@a}</b><i class={@a}></i>|

  attr(:row, :map, required: true)
  attr(:id, :string, default: nil)
  slot(:cell)

  def row(assigns) do
    ~H"""
    <tr id={@id} class={@row.class}>
      <td :for={cell <- @cell}>{render_slot(cell, @row)}</td>
    </tr>
    """
  end
end

defmodule ARIA.Test.LiveComponent do
  @moduledoc false
  use Phoenix.LiveComponent

  def render(assigns), do: ~H"<b></b>"
end

defmodule ARIA.Test.HEExPage do
  @moduledoc false
  use ARIA.Live
  use Phoenix.Component

  import ARIA.Test.Components

  @impl ARIA.Live
  def init(%{params: params}), do: %{count: 1, id: params["id"], title: "Count"}

  @impl ARIA.Live
  def submit(%{"add" => number}, state),
    do: %{state | count: state.count + String.to_integer(number)}

  @impl ARIA.Live
  def render(assigns) do
    ~H"""
    <.link navigate="/">All</.link>
    <.form for={%{}} action="" method="post" csrf_token={false}>
      <output>{@count}</output>
      <.button name="add" value="1">Add</.button>
    </.form>
    """
  end

  @impl ARIA.Live
  def document(state, page) do
    assigns = Map.put(state, :page, page)

    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <.live_title suffix=" - Shop">{@title} {@count}</.live_title>
      </head>
      <body>{@page}</body>
    </html>
    """
  end
end

defmodule ARIA.Template.HEExTest do
  # The templates of Phoenix LiveView. A failure after an update of LiveView can show that
  # the result of `~H` has a new form.
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template
  import ARIA.Template.Engine, only: [parts: 1, parts: 2]
  import ARIA.Test.Components
  import Phoenix.Component, only: [sigil_H: 2, live_component: 1]
  import Plug.Test

  alias ARIA.Live.Changes
  alias ARIA.Test.HEExPage
  alias ARIA.Test.Patch

  @guide "guides/liveview-templates.md"

  # The HTML of a page, with a short form of the markers.
  defp places(template) do
    "[page:" <> html =
      template
      |> parts()
      |> Changes.html()
      |> IO.iodata_to_binary()
      |> String.replace(~r/<\?start name="(.*?)">/, "[\\1:")

    html
    |> String.replace(~r/<\?marker name="(.*?)">/, "[\\1]")
    |> String.replace("<?end>", "]")
    |> String.replace_suffix("]", "")
  end

  defp changes(old, new), do: IO.iodata_to_binary(Changes.changes(parts(old), parts(new)))

  defp change(name, html),
    do: ~s(<template for="#{name}"><?start name="#{name}">#{html}<?end></template>)

  test "a value in text is a place, and for the other values, the element around them" do
    assigns = Map.new(one: 1, no: nil, class: "a", text: "<b>")

    for {template, html} <- [
          {~H|<b>{@one}</b><%= @text %>|, "<b>[1:1]</b>[2:&lt;b&gt;]"},
          {~H|<b class={@class} id={@no} title={@text}>{@no}</b>|,
           ~s(<b class="a" title="&lt;b&gt;">[1:]</b>)},
          {~H|{@one}<b class={@class}>{@no}</b><input disabled={@one == 1}>|,
           ~s([1:1][3:<b class="a">[2:]</b>][4:<input disabled>])},
          {~H|<script type="application/ld+json"><%= raw(~s({"a": 1})) %></script>{@one}|,
           ~s([1:<script type="application/ld+json">{"a": 1}</script>][2:1])},
          {~H|<title>{@one}</title><textarea>{@one}</textarea>{@one}|,
           "[1:<title>1</title>][2:<textarea>1</textarea>][3:1]"},
          {~H|<svg><text>{@one}</text></svg><i :if={@no}>{@one}</i><i :if={@one}>{@one}</i>|,
           "[1:<svg><text>1</text></svg>][2:][3:<i>[3.1:1]</i>]"},
          {~H|<p phx-no-curly-interpolation>{{1 2}}</p>{@one}|, "<p>{{1 2}}</p>[1:1]"},
          {~H|<.button name="a" disabled>Add {@one}</.button>|,
           ~s([1:<button class="button " disabled name="a">[1.1:Add [1.1.1:1]]</button>])},
          {~H|<svg><.button>{@one}</.button></svg>|,
           ~s(<svg><button class="button ">1</button></svg>)}
        ],
        do: assert(places(template) == html)
  end

  test "the name of an item is its key, or the id of its first element" do
    assigns = %{rows: [%{id: 1, class: "a"}, %{id: 2, class: nil}]}
    names = fn template -> Regex.scan(~r/\[1\.([^.]*?):/, places(template)) |> Enum.map(&tl/1) end

    assert names.(~H|<li :for={row <- @rows} id={"#{row.id}x"} />|) == [["1x"], ["2x"]]

    assert names.(~H|<li :for={row <- @rows} class="a" id={"r-#{row.id}"} />|) == [
             ["r-1"],
             ["r-2"]
           ]

    assert names.(~H|<li :for={row <- @rows} :key={"k #{row.id}"} id="a" />|) == [
             ["k%201"],
             ["k%202"]
           ]

    assert names.(~H"<li :for={row <- @rows} :key={{row.id}} />") == [["%7B1%7D"], ["%7B2%7D"]]
    assert names.(~H"<li :for={_ <- @rows} />") == [["1"], ["2"]]
    assert names.(~H|<li :for={_ <- @rows} id="same" />|) == [["1"], ["2"]]

    assert names.(~H|<.row :for={row <- @rows} row={row} id={"x#{row.id}"} />|) == [
             ["x1"],
             ["x2"]
           ]

    assert places(~H"<ul><li :for={_ <- []} /></ul>") == "<ul>[1:[1-last]]</ul>"

    # An element of an item is in the place of the item.
    assigns = %{one: 1}

    assert places(~H|<ul><li :for={_ <- [1]}><a b={@one}>{@one}</a>{@one}</li></ul>|) ==
             ~s(<ul>[1:[1.1:<li><a b="1">[1.1.1:1]</a>[1.1.3:1]</li>][1-last]]</ul>)

    assert places(~H|<ul><.pair :for={_ <- [1]} a={@one} /></ul>|) ==
             ~s(<ul>[1:[1.1:<b class="1">[1.1.1:1]</b><i class="1"></i>][1-last]]</ul>)

    assert places(~H|<p>{@one}<.pair a={@one} /></p>|) ==
             ~s(<p>[1:1][2:[2.2:<b class="1">[2.1:1]</b>][2.3:<i class="1"></i>]]</p>)
  end

  test "an initial value does not change the page" do
    page = fn text ->
      assigns = %{text: text}
      ~H|<input name="q" value={initial(@text)}>{initial(@text)}|
    end

    assert places(page.("<a>")) == ~s(<input name="q" value="&#60;a&#62;">&#60;a&#62;)
    assert changes(page.("a"), page.("b")) == ""
  end

  test "a page can have the two forms of a template" do
    assigns = %{one: 1, bold: ~HTML|<b>{{1}}</b>|}
    assert places(~H"<p>{@bold}</p>") == "<p>[1:<b>[1.1:1]</b>]</p>"
    assert places(~H"<p>{[@bold, 33, @bold]}</p>") == "<p>[1:<b>[1.1:1]</b>!<b>[1.2:1]</b>]</p>"
    assert places(~H"<svg>{@bold}</svg>") == "<svg><b>1</b></svg>"
    assert places(~HTML|<p>{{~H"<i>{@one}</i>"}}</p>|) == "<p>[1:<i>[1.1:1]</i>]</p>"
    assert places(~HTML|<p title="{{~H"{@one}"}}">|) == ~s(<p title="1">)

    assert places(~HTML|<ul>{{[~H"<li>{@one}</li>", ~H"<li>{@one}</li>"]}}</ul>|) ==
             "<ul>[1:[1.1:<li>[1.1.1:1]</li>][1.2:<li>[1.2.1:1]</li>][1-last]]</ul>"

    assert IO.iodata_to_binary(to_iodata(~H"<p>{@bold}</p>")) == "<p><b>1</b></p>"

    # The elements of a component.
    assigns = %{link: ~HTML|{{1}}<a b="{{2}}"></a>|}
    link = fn name -> ~s([1.#{name}:1][1.#{name + 1}:<a b="2"></a>]) end
    assert places(~H"<p>{@link}</p>") == "<p>[1:#{link.(1)}]</p>"
    assert places(~H"<p>{[@link, @link]}</p>") == "<p>[1:#{link.(1)}#{link.(3)}]</p>"
    assert places(~H"<svg>{@link}</svg>") == ~s(<svg>1<a b="2"></a></svg>)
  end

  test "a component with a process of LiveView has a clear error" do
    assigns = %{}
    template = ~H|<.live_component module={ARIA.Test.LiveComponent} id="a" />|
    assert_raise ArgumentError, ~r/ARIA.Test.LiveComponent.*LiveView/, fn -> parts(template) end
  end

  property "the changes make the new page from the old page" do
    check all(old <- state(), new <- state(), max_runs: 200) do
      old = parts(page(old))
      # A page that knows the page before it is the same page.
      assert parts(page(new), old) == parts(page(new))
      new = parts(page(new), old)
      [old_html, new_html] = for page <- [old, new], do: IO.iodata_to_binary(Changes.html(page))
      assert Patch.apply(old_html, Changes.changes(old, new)) == new_html
      version = old |> Changes.version("") |> String.trim_trailing(".")
      assert Patch.apply(old_html, Changes.changes_since(version, new)) == new_html
      assert IO.iodata_to_binary(Changes.changes(new, new)) == ""

      names = for [_all, name] <- Regex.scan(~r/<\?\w+ name="(.*?)">/, new_html), do: name
      assert names == Enum.uniq(names)
    end
  end

  property "a value that is different changes only its place" do
    check all(state <- state(), state.rows != []) do
      for {row, index} <- Enum.with_index(state.rows) do
        new = %{state | rows: List.replace_at(state.rows, index, %{row | count: 9})}
        assert changes(page(state), page(new)) == change("3.row-#{row.id}.1.1.1", 9)
      end
    end
  end

  defp page(assigns) do
    ~H"""
    <h1 class={@class}>{@error}</h1>
    <table>
      <tbody>
        <.row :for={row <- @rows} row={row} id={"row-#{row.id}"}>
          <:cell :let={row}>{row.count}</:cell>
        </.row>
      </tbody>
    </table>
    <.button :if={@class == "a"} class={@class}>{@error}</.button>
    """
  end

  defp state do
    classes = frequency([{9, constant("a")}, {1, constant("b")}])
    row = fixed_map(%{id: integer(1..6), class: classes, count: integer(1..2)})

    fixed_map(%{
      rows: map(list_of(row, max_length: 8), &Enum.uniq_by(&1, fn row -> row.id end)),
      class: classes,
      error: member_of(["", "bad"])
    })
  end

  test "the page of the guide" do
    [_all, code] = Regex.run(~r/```elixir\n(defmodule .*?)```/s, File.read!(@guide))
    code |> String.replace("MyApp", "ARIA.Template.HEExTest") |> Code.compile_string()
    page = Module.concat(__MODULE__, Tasks)

    html = page.call(conn(:post, "/", %{"task" => "<b>"}), []).resp_body
    assert html =~ ~s(<h1><?start name="1">2<?end> tasks</h1>)

    assert html =~
             ~s(<?start name="2.task-1"><li id="task-1"><?start name="2.task-1.1">&lt;b&gt;<?end>)

    refute html =~ "csrf"

    [old, new] = for tasks <- [["a"], ["a", "b"]], do: page.render(%{tasks: tasks})
    assert changes(old, new) =~ ~r/^<template for="1">.*<template for="2-last">/
  end

  test "a page and its document" do
    html = HEExPage.call(conn(:get, "/"), []).resp_body
    assert html =~ ~r{name="document[\d.]+">\s*<title[^>]*>Count 1 - Shop</title>}
    assert html =~ ~r{<output><\?start name="[\d.]+">1<\?end></output>}
    assert html =~ ~r{<body><aria-live page="[\w-]+/[\d.]+"><\?start name="page">}

    html = HEExPage.call(conn(:post, "/", %{"add" => "2"}), []).resp_body
    assert html =~ ~r{<output><\?start name="[\d.]+">3<\?end></output>}

    # A different title is not a different document.
    [one, two] =
      for count <- [1, 2],
          do: ARIA.Live.document(HEExPage, %{count: count, title: "Count"})

    {changes, ^two} = Changes.document_changes(one, two)

    assert IO.iodata_to_binary(changes) =~
             ~r{^<template for="document[^>]*><[^>]*>\s*<title[^>]*>Count 2 - Shop}
  end
end
