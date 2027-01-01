defmodule ARIA.TemplateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template
  import ARIA.Template.Engine, only: [parts: 1, place: 2]

  alias ARIA.Live.Changes
  alias ARIA.Test.Patch

  defp html(template), do: template |> to_iodata() |> IO.iodata_to_binary()

  test "a template has the variables, the conditions, and the lists of Elixir" do
    name = "Tea"
    items = [1, 2]

    template = ~HTML"""
    <% name = name <> "!" %><h1><%= name %></h1>
    <%= for item <- items do %><li>{{item}}</li><% end %><%= if false do %>no<% end %>
    """

    assert html(template) =~ "<h1>Tea!</h1>\n<li>1</li><li>2</li>\n"

    assert html(~HTML|{{:atom}} {{1.5}} {{raw "<b>"}} {{["a", ["&"], 1]}} {{nil}}|) ==
             "atom 1.5 <b> a&#38;1 "
  end

  property "a value cannot add a tag or leave an attribute" do
    check all(text <- string(:printable), attack <- member_of([~s(">), "<b>", "'", "&", ""])) do
      value = text <> attack
      html = html(~HTML|<p title="{{value}}">{{value}}</p>|)
      assert html == html(~HTML|<p title="<%= value %>"><%= value %></p>|)
      assert [_, one, two] = Regex.run(~r/^<p title="([^"<>']*)">([^"<>']*)<\/p>$/s, html)
      assert one == two and unescape(one) == value
    end
  end

  defp unescape(text),
    do: Regex.replace(~r/&#(\d+);/, text, fn _all, code -> <<String.to_integer(code)>> end)

  test "a value in text is a place, and the other values change the place around them" do
    for {template, html} <- [
          {~HTML|<b>{{1}}</b><%= 2 %>|, "<b>[1:1]</b>[2:2]"},
          {~HTML|<b a="{{1}}" b={{2}} c="d {{3}}">{{4}}</b>|,
           ~s(<b a="1" b="2" c="d 3">[1:4]</b>)},
          {~HTML|<title>{{1}}</title><textarea>{{2}}</TEXTAREA>{{3}}|,
           "<title>1</title><textarea>2</TEXTAREA>[1:3]"},
          {~HTML|<p><template shadowrootmode="open">{{1}}<template>{{2}}</template>{{3}}</template>{{4}}|,
           ~s(<p><template shadowrootmode="open">1<template>2</template>3</template>[1:4])},
          {~HTML|<svg width="1"/>{{1}}<svg><path/><g>{{2}}</g></svg>{{3}}</svg>{{4}}|,
           ~s(<svg width="1"/>[1:1]<svg><path/><g>2</g></svg>[2:3]</svg>[3:4])},
          {~HTML|<svg>{{bold(1)}}</svg><b a="{{rows([1])}}">{{bold(2)}}</b>|,
           ~s(<svg><b>1</b></svg><b a="<i>1</i>">[1:<b>[1.1:2]</b>]</b>)},
          {~HTML|{{initial 1}}<%= if true do %>{{2}}<% end %><%= if false do %>{{3}}<% end %>|,
           "1[2:2][3:]"}
        ],
        do: assert(places(template) == html)
  end

  defp bold(text), do: ~HTML|<b>{{text}}</b>|
  defp rows(list), do: for(item <- list, do: ~HTML|<i>{{item}}</i>|)

  # The HTML of a page, with a short form of the markers.
  defp places(template) do
    html = template |> parts() |> Changes.html() |> IO.iodata_to_binary()
    "[page:" <> html = String.replace(html, ~r/<\?start name="(.*?)">/, "[\\1:")

    html
    |> String.replace(~r/<\?marker name="(.*?)">/, "[\\1]")
    |> String.replace("<?end>", "]")
    |> String.replace_suffix("]", "")
  end

  test "the name of an item is the id of its first element" do
    id = "a b"

    for {item, name} <- [
          {~HTML|<li id="x">|, "x"},
          {~HTML|
            <li class="a" hidden title='id="y"' ID = 'x-{{1}}' id="z">|, "x-1"},
          {~HTML|<li id=x_1>|, "x_1"},
          {~HTML|<!-- <b id="a"> --> <li id="x">|, "x"},
          {~HTML|<li class={{nil}} id={{id}}>|, "a%20b"},
          {~HTML|<li id="{{raw(~s(<?end>"))}}">|, "%3C%3Fend%3E%22"},
          {~HTML|<li id="é.1">|, "%C3%A9%2E1"},
          # A component around the item.
          {~HTML| {{~HTML(<li id="x">)}} |, "x"},
          # There is no `id`: the name is the number.
          {~HTML|<li data-id="x">|, "1"},
          {~HTML|<li><b id="x">|, "1"},
          {~HTML|text <b id="x">|, "1"},
          {~HTML|<li id={{nil}}>|, "1"},
          {~HTML|<li id="">|, "1"},
          {~HTML||, "1"},
          {raw(~s(<li id="x">)), "1"}
        ] do
      assert [{:list, "1", [{:place, ^name, _parts}]}] = tl(parts(~HTML|<ul>{{[item]}}|))
    end

    [item, other] = for id <- ["x", "y"], do: ~HTML|<li id="{{id}}">|
    names = fn list -> for {:place, name, _parts} <- elem(place("1", list), 2), do: name end
    assert names.([item, other]) == ["x", "y"]
    assert names.([item, other, item]) == ["1", "2", "3"]
    assert names.([item, "text"]) == ["1", "2"]
    assert names.([[item], other]) == ["1", "2"]
    assert names.([]) == []
  end

  property "the changes make the new page from the old page" do
    check all(old <- page(), new <- page(), max_runs: 300) do
      [old_html, new_html] = for page <- [old, new], do: IO.iodata_to_binary(Changes.html(page))
      assert Patch.apply(old_html, Changes.changes(old, new)) == new_html
      assert Patch.apply(old_html, Changes.changes_since(Changes.version(old), new)) == new_html
      assert IO.iodata_to_binary(Changes.changes(new, new)) == ""
      assert IO.iodata_to_binary(Changes.changes_since(Changes.version(new), new)) == ""

      # Each name is in the page one time.
      names = for [_all, name] <- Regex.scan(~r/<\?\w+ name="(.*?)">/, new_html), do: name
      assert names == Enum.uniq(names)
    end
  end

  property "a value that is different changes only its places" do
    check all(state <- state(), rows = Enum.uniq_by(state.rows, & &1.id), rows != []) do
      state = %{state | rows: rows, ids: true}

      for {row, index} <- Enum.with_index(rows) do
        new = %{state | rows: List.replace_at(rows, index, %{row | count: 9})}

        assert IO.iodata_to_binary(Changes.changes(page(state), page(new))) ==
                 change("2.row-#{row.id}.2", 9) <> change("4.#{row.id}.1", 9)
      end
    end
  end

  defp change(name, html),
    do: ~s(<template for="#{name}"><?start name="#{name}">#{html}<?end></template>)

  test "a list that becomes a text changes only its place" do
    page = fn value -> parts(~HTML|a {{value}}|) end
    changes = fn old, new -> IO.iodata_to_binary(Changes.changes(page.(old), page.(new))) end
    list = [~HTML|<li id="x">{{1}}</li>|]
    assert changes.(list, nil) == change("1", "")

    assert changes.(nil, list) ==
             change(
               "1",
               ~s(<?start name="1.x"><li id="x"><?start name="1.x.1">1<?end></li><?end><?marker name="1-last">)
             )
  end

  test "a list with only new items changes as one place" do
    page = fn ids -> parts(~HTML|<ul>{{for id <- ids, do: ~HTML(<li id="{{id}}">)}}</ul>|) end
    changes = fn old, new -> IO.iodata_to_binary(Changes.changes(page.(old), page.(new))) end
    items = ~s(<?start name="1.c"><li id="c"><?end><?marker name="1-last">)
    assert changes.(["a", "b"], ["c"]) == change("1", items)
    last = ~s(<template for="1-last"><?start name="1.a"><li id="a"><?end>)
    assert changes.([], ["a"]) == last <> ~s(<?marker name="1-last"></template>)
  end

  test "an initial value does not change the page" do
    page = fn text ->
      parts(~HTML|<p id="a-{{initial text}}">{{initial text}} <input value="{{initial text}}">|)
    end

    assert IO.iodata_to_binary(Changes.changes(page.("a"), page.("b"))) == ""
  end

  test "a document has its title, and the hash of the other parts" do
    document = fn title, nonce, text ->
      template = ~HTML"""
      <!doctype html><TITLE lang="en">{{title}} - Shop</title >
      <link nonce="{{initial nonce}}">{{text}}{{[bold(text)]}}
      """

      Changes.document(parts(template))
    end

    assert {"a &#38; b - Shop", hash} = document.("a & b", 1, "c")
    assert {"b - Shop", ^hash} = document.("b", 2, "c")
    assert {"b - Shop", other} = document.("b", 2, "d")
    assert other != hash
    assert {nil, _hash} = Changes.document(parts(~HTML|<titles>a</titles>|))
  end

  test "a page of a different application is new" do
    page = parts(~HTML|{{1}}|)
    all = ~s(<template for="page"><?start name="page"><?start name="1">1<?end><?end></template>)

    for version <- ["", "1.2"],
        do: assert(IO.iodata_to_binary(Changes.changes_since(version, page)) == all)
  end

  test "after a new connection, a form around a different value keeps its text" do
    page = fn names, count ->
      parts(~HTML"""
      {{~HTML|<form><ul>{{for name <- names, do: ~HTML(<li id="{{name}}">)}}</ul><input>{{count}}</form>|}}
      """)
    end

    version = Changes.version(page.([], 1))
    html = IO.iodata_to_binary(Changes.changes_since(version, page.(["a"], 2)))

    assert for([_all, name] <- Regex.scan(~r/<template for="(.*?)">/, html), do: name) == [
             "1.1",
             "1.2"
           ]

    refute html =~ "<input>"
  end

  # A page with a list of rows, in each sequence, and a place in each row.
  defp page(state) do
    parts(~HTML"""
    <h1 class="{{state.class}}">{{state.error}}</h1>
    <table><tbody>{{Enum.map(state.rows, &row(&1, state.ids))}}</tbody></table>
    <%= if state.class == "a" do %><p>{{state.error}}</p>{{bold(state.error)}}<% end %>
    <%= for row <- state.rows do %><p id="{{row.id}}">{{row.count}}</p><% end %>
    """)
  end

  defp row(row, ids) do
    ~HTML"""
    <tr id="{{ids && "row-#{row.id}"}}" class="{{row.class}}">
      <td>{{row.class}}</td><td>{{row.count}}</td>
    </tr>
    """
  end

  defp page, do: map(state(), &page/1)

  defp state do
    classes = frequency([{9, constant("a")}, {1, constant("b")}])
    row = fixed_map(%{id: integer(1..6), class: classes, count: integer(1..2)})

    rows =
      one_of([
        list_of(row, max_length: 8),
        map(list_of(row), &Enum.uniq_by(&1, fn row -> row.id end))
      ])

    fixed_map(%{
      rows: rows,
      ids: frequency([{9, constant(true)}, {1, constant(nil)}]),
      class: classes,
      error: member_of(["", "bad"])
    })
  end
end
