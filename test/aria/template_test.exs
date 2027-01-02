defmodule ARIA.TemplateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template
  import ARIA.Template.Engine, only: [parts: 1, parts: 2]

  alias ARIA.Live.Changes
  alias ARIA.Test.Patch
  alias ARIA.Test.Told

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

  test "a value in text is a place, and for the other values, the element around them" do
    for {template, html} <- [
          {~HTML|<b>{{1}}</b><%= 2 %>|, "<b>[1:1]</b>[2:2]"},
          {~HTML|<i>{{0}}</i><b a="{{1}}" b={{2}} c="d {{3}}">{{4}}</b>|,
           ~s(<i>[1:0]</i>[3:<b a="1" b="2" c="d 3">[2:4]</b>])},
          {~HTML|<title>{{1}}</title><textarea>{{2}}</TEXTAREA>{{3}}|,
           "[1:<title>1</title>][2:<textarea>2</TEXTAREA>][3:3]"},
          {~HTML|<style><%= 1 %></style><script><%= 2 %></script>{{3}}|,
           "[1:<style>1</style>][2:<script>2</script>][3:3]"},
          # An element with a shadow root gets a new one only with a new element.
          {~HTML|{{0}}<p><template shadowrootmode="open">{{1}}<template>{{2}}</template>{{3}}</template>{{4}}</p>|,
           ~s([1:0][3:<p><template shadowrootmode="open">1<template>2</template>3</template>[2:4]</p>])},
          {~HTML|<svg width="{{0}}"/>{{1}}<svg><path/><g>{{2}}</g></svg>{{3}}</svg>{{4}}|,
           ~s([1:<svg width="0"/>][2:1][3:<svg><path/><g>2</g></svg>][4:3]</svg>[5:4])},
          {~HTML|<svg>{{bold(1)}}</svg><b a="{{rows([1])}}">{{bold(2)}}</b>|,
           ~s([1:<svg><b>1</b></svg>][3:<b a="<i>1</i>">[2:<b>[2.1:2]</b>]</b>])},
          {~HTML|{{initial 1}}<%= if true do %>{{2}}<% end %><%= if false do %>{{3}}<% end %>|,
           "1[2:2][3:]"},
          # A list of values is one place. With a template or a list in it, it has items.
          {~HTML|{{["a", 1]}}{{["a", ["b", 1]]}}|, "[1:a1][2:[2.1:a][2.2:b1][2-last]]"},
          {~HTML|a<p a="{{bold(rows([1, 2]))}}"></p>|,
           ~s(a[1:<p a="<b><i>1</i><i>2</i></b>"></p>])}
        ],
        do: assert(places(template) == html)
  end

  test "the place of an element ends at the end of the element" do
    for {template, html} <- [
          {~HTML|<div><div a={{1}}><div></div></div></div>{{2}}|,
           ~s(<div>[1:<div a="1"><div></div></div>]</div>[2:2])},
          {~HTML|<a b={{1}}><a b={{2}}></a>{{3}}</a>|, ~s(<a b="1">[1:<a b="2"></a>][2:3]</a>)},
          {~HTML|{{0}}<a b={{1}}><a b={{2}}></a>{{3}}</a>|,
           ~s([1:0][4:<a b="1">[2:<a b="2"></a>][3:3]</a>])},
          {~HTML|{{0}}<input a={{1}}><IMG alt={{2}}/><p>|,
           ~s([1:0][2:<input a="1">][3:<IMG alt="2"/>]<p>)},
          # An element with no end is in the place of the element around it.
          {~HTML|{{0}}<ul><li a={{1}}>b<li></ul><p a={{2}}>|,
           ~s([1:0][2:<ul><li a="1">b<li></ul>]<p a="2">)},
          # An initial value does not change the element, but a second value does.
          {~HTML|{{0}}<a b={{initial 1}}></a><a b={{initial 1}} c={{2}}></a>|,
           ~s([1:0]<a b="1"></a>[3:<a b="1" c="2"></a>])},
          {~HTML|{{0}}</p><a></b><p a={{1}}></p>|, ~s([1:0]</p><a></b>[2:<p a="1"></p>])},
          # The browser adds `<tbody>` and `<colgroup>`.
          {~HTML|{{0}}<table><col a={{1}}><tr a={{2}}><td a={{3}}></td></tr></table>|,
           ~s([1:0][3:<table><col a="1"><tr a="2">[2:<td a="3"></td>]</tr></table>])},
          {~HTML|{{0}}<table><tbody><tr a={{1}}></tr></tbody></table>|,
           ~s([1:0]<table><tbody>[2:<tr a="1"></tr>]</tbody></table>)},
          # No marker can be around these elements.
          {~HTML|<html lang={{1}}><head a={{2}}></head><body a={{3}}>{{4}}</body></html>|,
           ~s(<html lang="1"><head a="2"></head><body a="3">[1:4]</body></html>)},
          # A condition in a tag, and a template that is one element.
          {~HTML|{{0}}<p <%= if true do %>a="{{1}}"<% end %>>{{2}}</p>|,
           ~s([1:0][3:<p a="1">[2:2]</p>])},
          {~HTML|{{0}}<%= if true do %> <p a={{1}}>{{2}}</p> <% end %>|,
           ~s([1:0][2: <p a="1">[2.1:2]</p> ])},
          {~HTML|{{0}}<%= if true do %></p><p a={{1}}><% end %>|, ~s([1:0][2:</p><p a="1">])}
        ],
        do: assert(places(template) == html)
  end

  test "an element of an item is in the place of the item" do
    row = fn id -> ~HTML|<li id="{{id}}"><a b="{{id}}">{{id}}</a>{{link(id)}}</li>| end

    # The component has its own place, and its element.
    assert places(~HTML|<ul>{{[row.(5)]}}</ul>|) ==
             ~s(<ul>[1:[1.5:<li id="5"><a b="5">[1.5.1:5]</a>) <>
               ~s([1.5.3:[1.5.3.1:5][1.5.3.2:<a b="5"></a>]]</li>][1-last]]</ul>)
  end

  defp link(id), do: ~HTML|{{id}}<a b="{{id}}"></a>|

  test "a value in the JSON of a script is JSON" do
    text = ~s(</script> "é"\n{{1}})
    offer = ~HTML|, "offer": {"price": {{1.5}}}|

    for {template, html} <- [
          {~HTML|<script type="application/json">{{[1]}}</script>{{1}}|, "[1]"},
          {~HTML|<SCRIPT type='importmap'>{{[1]}}</script >{{1}}|, "[1]"},
          {~HTML|<script type="speculationrules" a={{1}}>{{[1]}}</script>{{1}}|, "[1]"},
          {~HTML|<script type="application/json"><%= [1] %></script>{{1}}|, "[1]"},
          {~HTML|<script type="application/json">[<%= for n <- [1, 2] do %>{{n}}, <% end %>3]</script>{{1}}|,
           "[1, 2, 3]"},
          {~HTML|<script type="text/plain">{{[1]}}</script>{{1}}|, "{{[1]}}"},
          {~HTML|<script>{{[1]}}</script>{{1}}|, "{{[1]}}"}
        ],
        do: assert(html(template) =~ ~r/<script[^>]*>#{Regex.escape(html)}<\/script ?>1$/i)

    html = html(json(text, offer))

    assert [_all, json] =
             Regex.run(~r/^<script type='application\/ld\+json'>(.*?)<\/script>/s, html)

    assert JSON.decode!(json) == %{
             "{" => "\"{",
             "name" => text,
             "list" => [1, nil],
             "offer" => %{"price" => 1.5}
           }

    [old, new] = for text <- [text, "b"], do: parts(~HTML|{{1}}{{json(text, offer)}}|)
    assert IO.iodata_to_binary(Changes.changes(old, new)) =~ ~r/^<template for="2"><\?start/
  end

  defp json(text, offer) do
    ~HTML"""
    <script type='application/ld+json'>{"{": "\"{", "name": {{text}}, "list": {{[1, nil]}}
    <%= if text do %>{{offer}}<% end %><%= if !text do %>{{offer}}<% end %>}</script>
    """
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
      assert ["<ul>", {:list, "1", [{:item, ^name, _, _, _}]}] = parts(~HTML|<ul>{{[item]}}|)
    end

    [item, other] = for id <- ["x", "y"], do: ~HTML|<li id="{{id}}">|
    names = fn list -> for item <- elem(hd(parts(~HTML|{{list}}|)), 2), do: elem(item, 1) end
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
      assert Patch.apply(old_html, Changes.changes_since(version(old), new)) == new_html
      assert IO.iodata_to_binary(Changes.changes(new, new)) == ""
      assert IO.iodata_to_binary(Changes.changes_since(version(new), new)) == ""

      # Each name is in the page one time.
      names = for [_all, name] <- Regex.scan(~r/<\?\w+ name="(.*?)">/, new_html), do: name
      assert names == Enum.uniq(names)
    end
  end

  property "a page that knows the page before it has the same HTML and the same changes" do
    check all(old <- state(), new <- state()) do
      old = page(old)
      page = new |> template() |> parts(old)
      new = page(new)
      assert IO.iodata_to_binary(Changes.html(page)) == IO.iodata_to_binary(Changes.html(new))
      assert version(page) == version(new)

      assert IO.iodata_to_binary(Changes.changes(old, page)) ==
               IO.iodata_to_binary(Changes.changes(old, new))
    end
  end

  test "an item with the same values makes its text and its name one time" do
    told = &%Told{text: &1}

    item = fn text ->
      ~HTML|<li id="{{told.(String.downcase(text))}}">{{told.(text)}}</li>|
    end

    list = fn texts -> ~HTML|<ul>{{Enum.map(texts, item)}}</ul>| end

    page = parts(list.(["A", "B", "C"]))
    assert texts() == ["a", "b", "c"]
    assert IO.iodata_to_binary(Changes.html(page)) =~ ~r/A<.*B<.*C</
    assert texts() == ["a", "A", "b", "B", "c", "C"]

    changes = fn texts ->
      new = parts(list.(texts), page)
      names = texts()
      {names, IO.iodata_to_binary(Changes.changes(page, new)), texts()}
    end

    # The same items, and no item in front.
    assert changes.(["A", "B", "C"]) == {[], "", []}
    assert changes.(["B", "C"]) == {[], ~s(<template for="1.a"></template>), []}

    # A new item in front, and no item at the end. The second template has the next item.
    assert {["x"], html, ["x", "X", "a", "A"]} = changes.(["X", "A", "B"])
    assert html =~ ~r/^<template for="1.c"><\/template><template for="1.a">.*X.*A.*<\/template>$/s

    # An item with a different value: its text from before, and the new one.
    other = ~HTML|<li id="b">{{told.("D")}}</li>|
    changed = ~HTML|<ul>{{[item.("A"), other, item.("C")]}}</ul>|
    new = parts(changed, page)
    assert texts() == []
    assert IO.iodata_to_binary(Changes.changes(page, new)) =~ "D"
    assert texts() == ["b", "B", "D"]
  end

  test "the names of the items do not depend on the page before" do
    list = fn ids -> ~HTML|{{for id <- ids, do: ~HTML(<li id="{{id}}">)}}| end
    names = fn page -> for item <- elem(hd(page), 2), do: elem(item, 1) end
    page = parts(list.(["a", "a"]))
    assert names.(page) == ["1", "2"]
    assert names.(parts(list.(["a"]), page)) == ["a"]
    assert names.(parts(list.(["a", "a", "b"]), page)) == ["1", "2", "3"]
  end

  defp texts do
    receive do
      {:text, text} -> [text | texts()]
    after
      0 -> []
    end
  end

  # The version of a page with no document.
  defp version(page), do: page |> Changes.version("") |> String.trim_trailing(".")

  property "a value that is different changes only its places" do
    check all(state <- state(), rows = Enum.uniq_by(state.rows, & &1.id), rows != []) do
      state = %{state | rows: rows, ids: true}

      for {row, index} <- Enum.with_index(rows) do
        new = %{state | rows: List.replace_at(rows, index, %{row | count: 9})}

        assert IO.iodata_to_binary(Changes.changes(page(state), page(new))) ==
                 change("3.row-#{row.id}.2", 9) <> change("5.#{row.id}.1", 9)
      end
    end
  end

  defp change(name, html),
    do: ~s(<template for="#{name}"><?start name="#{name}">#{html}<?end></template>)

  test "a list changes its items, and a list in which no item stays is one place" do
    page = fn texts ->
      parts(~HTML|<ul>{{for text <- texts, do: ~HTML(<li id="{{text}}">{{text}}</li>)}}</ul>|)
    end

    names = fn old, new ->
      html = IO.iodata_to_binary(Changes.changes(page.(old), page.(new)))
      for [_all, name] <- Regex.scan(~r/<template for="(.*?)">/, html), do: name
    end

    assert names.(["a", "b"], ["c", "d"]) == ["1"]
    assert names.(["a", "b"], []) == ["1"]
    assert names.([], ["a", "b"]) == ["1-last"]
    assert names.(["a", "b"], ["a", "b", "c", "d"]) == ["1-last"]
    assert names.(["a", "b"], ["c", "d", "a", "b"]) == ["1.a"]
    assert names.(["a", "b", "c"], ["a", "c"]) == ["1.b"]
    # An item that goes to a different position, and a different sequence.
    assert names.(["a", "b", "c"], ["b", "c", "a"]) == ["1.a", "1-last"]
    assert names.(["a", "b", "c", "d"], ["d", "c", "b", "a"]) == ["1"]
  end

  test "an item with no id, or with the id of a different item, keeps its number" do
    for id <- [nil, "same"] do
      page = fn texts, old ->
        parts(~HTML|{{for text <- texts, do: ~HTML(<p id="{{id}}">{{text}}</p>)}}|, old)
      end

      old = page.(["a", "b", "c"], nil)
      new = page.(["a", "x", "c"], old)
      html = IO.iodata_to_binary(Changes.changes(old, new))
      assert [[_all, "1.2" <> _]] = Regex.scan(~r/<template for="(.*?)">/, html)
      assert html =~ "x"
      assert Changes.html(new) == Changes.html(page.(["a", "x", "c"], nil))
    end
  end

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
      parts(
        ~HTML|<p id="a-{{initial text}}">{{initial text}} <input value="{{initial text}}" title="Text">|
      )
    end

    assert IO.iodata_to_binary(Changes.changes(page.("a"), page.("b"))) == ""
  end

  property "the changes make the new document from the old document" do
    check all(old <- document(), new <- document(), max_runs: 300) do
      page = ~s(<aria-live version="1">page</aria-live>)
      [old_html, new_html] = for html <- [old, new], do: Changes.document_html(html, page)
      same? = Changes.same_document?(old, new)

      for base <- [old, Changes.document_version(old)] do
        {changes, shown} = Changes.document_changes(base, new)
        changes = IO.iodata_to_binary(changes)

        if same? do
          assert shown == new
          assert same_nonce(Patch.apply(old_html, changes)) == same_nonce(new_html)
        else
          # The browser keeps its document.
          assert {changes, shown} == {"", base}
        end

        refute changes =~ "aria-live"
      end

      assert {[], ^new} = Changes.document_changes(Changes.document_version(new), new)
    end
  end

  # An initial value does not change.
  defp same_nonce(html), do: String.replace(html, ~r/ nonce=".*?"/, "")

  # A document with the page in a component, in a condition, and in a list.
  defp document do
    text = member_of(["a", "b"])
    wide = frequency([{9, constant(true)}, {1, constant(false)}])
    lang = frequency([{9, constant("en")}, {1, constant("fr")}])

    map(
      fixed_map(%{
        text: text,
        icon: text,
        wide: wide,
        lang: lang,
        list: wide,
        rows: list_of(text)
      }),
      fn state ->
        body = body(state, {:safe, [{:page, []}]})

        parts(~HTML"""
        <html lang="{{state.lang}}">
          <head><title>{{state.text}} - Shop</title><link rel="icon" href="{{state.icon}}"></head>
          {{if state.list, do: [body], else: body}}
        </html>
        """)
      end
    )
  end

  defp body(state, page) do
    ~HTML"""
    <body nonce="{{initial make_ref() |> inspect()}}"><nav a="{{initial 1}}">{{state.text}}</nav>
    <%= if state.wide do %><main>{{page}}</main>{{state.icon}}<% else %>{{page}}<% end %>
    {{for row <- state.rows, do: bold(row)}}</body>
    """
  end

  test "a new initial value does not change a document" do
    [old, new] =
      for nonce <- [1, 2],
          do: parts(~HTML|<body><script nonce="{{initial nonce}}"></script>{{3}}|)

    assert Changes.document_changes(Changes.document_version(old), new) == {[], new}
  end

  test "a document with places needs the tags of its parts" do
    page = {:safe, [{:page, []}]}
    html = fn template -> Changes.document_html(parts(template), "page") end
    assert html.(~HTML|<title>a</title>{{page}}|) == "<title>a</title>page"
    head = ~HTML|<HEAD><title>{{1}}</title></HEAD>|
    assert html.(~HTML|{{head}}<body a>{{page}}|) =~ ~s(<?start name="document.1">)

    for template <- [~HTML|{{head}}{{page}}|, ~HTML|<header></header><body>{{1}}{{page}}|],
        do: assert_raise(ArgumentError, ~r/<head> and <body>/, fn -> html.(template) end)
  end

  test "a version of a user is no version" do
    for version <- ["", "1", "1.2", "1.2.3", "1.2.3.4.5"],
        do: assert(Changes.versions(version) == {"", ""})

    assert Changes.versions("1.2.3.4") == {"1.2", "3.4"}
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
      {{~HTML|<form><ul>{{for name <- names, do: ~HTML(<li id="{{name}}">)}}</ul><input title="Text">{{count}}</form>|}}
      """)
    end

    version = version(page.([], 1))
    html = IO.iodata_to_binary(Changes.changes_since(version, page.(["a"], 2)))

    assert for([_all, name] <- Regex.scan(~r/<template for="(.*?)">/, html), do: name) == [
             "1.1",
             "1.2"
           ]

    refute html =~ "<input>"
  end

  # A page with a list of rows, in each sequence, and a place in each row.
  defp page(state), do: state |> template() |> parts()

  defp template(state) do
    ~HTML"""
    <h1 class="{{state.class}}">{{state.error}}</h1>
    <table><tbody>{{Enum.map(state.rows, &row(&1, state.ids))}}</tbody></table>
    <%= if state.class == "a" do %><p>{{state.error}}</p>{{bold(state.error)}}<% end %>
    <%= for row <- state.rows do %><p id="{{row.id}}">{{row.count}}</p><% end %>
    """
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
