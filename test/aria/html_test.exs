defmodule ARIA.HTMLTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ARIA.HTML
  alias ARIA.Template.Engine

  # The nodes as texts and `{tag, attributes, nodes}`.
  defp parse(html), do: html |> HTML.parse() |> nodes()

  defp nodes(nodes) do
    for node <- nodes do
      if is_binary(node), do: node, else: {node.tag, node.attributes, nodes(node.children)}
    end
  end

  test "an element can have no end tag" do
    assert parse("<ul><li>a<li>b<ul><li>c</ul><li>d</ul>") ==
             [
               {"ul", [],
                [
                  {"li", [], ["a"]},
                  {"li", [], ["b", {"ul", [], [{"li", [], ["c"]}]}]},
                  {"li", [], ["d"]}
                ]}
             ]

    assert parse("<p>a<p>b<div>c</div><br>d") ==
             [{"p", [], ["a"]}, {"p", [], ["b"]}, {"div", [], ["c"]}, {"br", [], []}, "d"]

    assert parse("<table><tr><td>a<th>b<tr><td>c</table>") ==
             [
               {"table", [],
                [
                  {"tr", [], [{"td", [], ["a"]}, {"th", [], ["b"]}]},
                  {"tr", [], [{"td", [], ["c"]}]}
                ]}
             ]

    assert parse("<option>a</p></b><option>b") == [{"option", [], ["a"]}, {"option", [], ["b"]}]
    assert parse("<svg/>a<b/>c") == [{"svg", [], []}, "a", {"b", [], ["c"]}]
    assert parse("<b><i>a</b>c") == [{"b", [], [{"i", [], ["a"]}]}, "c"]
  end

  test "an attribute has each form of the quotes, and the first one stays" do
    assert parse(~s(<A B = "1>"c='2"' d=3 e F=&amp; b=4/ >)) ==
             [{"a", [{"b", "1>"}, {"c", "2\""}, {"d", "3"}, {"e", ""}, {"f", "&"}], []}]
  end

  test "a comment, a script, and a marker are not in the nodes" do
    html =
      ~s(<!doctype html><!-- <b> > --><?start name="1">a<?end><script>"<b>"</script><svg><path/><g></g></svg>)

    assert parse(html) == [
             "a",
             {"script", [], []},
             {"svg", [], [{"path", [], []}, {"g", [], []}]}
           ]
  end

  test "a text can have a character by its number or its name" do
    assert parse("&lt;&#60;&#x3C;&hellip;&other;&#0;&#xFFFFFFF; a & b") == [
             "<<<…&other;\uFFFD\uFFFD a & b"
           ]

    assert parse("<textarea>\n\n<b>&amp;</textarea>") == [{"textarea", [], ["\n<b>&"]}]
  end

  test "a text that ends in a tag has the elements before it" do
    for {html, nodes} <- [
          {"a<", ["a", "<"]},
          {"<b a=", []},
          {"<b><!-- ", [{"b", [], []}]},
          {"<title>a", [{"title", [], ["a"]}]}
        ],
        do: assert(parse(html) |> Enum.reject(&(&1 == {"b", [{"a", ""}], []})) == nodes)

    assert parse("1 < 2 <3") == ["1 ", "<", " 2 ", "<", "3"]
  end

  test "a slot of a shadow root has the nodes of the element" do
    html = """
    <x-a><template shadowrootmode="open"><h1><slot name="title">none</slot></h1><slot></slot><slot name="b">none</slot></template>\
    text<b slot="title">T</b></x-a>\
    """

    assert parse(html) ==
             [
               {"x-a", [],
                [
                  {"h1", [],
                   [
                     {"slot", [{"filled", ""}, {"name", "title"}],
                      [{"b", [{"slot", "title"}], ["T"]}]}
                   ]},
                  {"slot", [{"filled", ""}], ["text"]},
                  {"slot", [{"filled", ""}, {"name", "b"}], ["none"]}
                ]}
             ]
  end

  property "each text gives nodes" do
    part =
      member_of(
        ~w(< > / " ' = a b <p> </p> <!-- --> <? <script </script> <svg <title> & ; &# x3c é li ul) ++
          [" ", "\n", "\0"]
      )

    check all(parts <- list_of(part, max_length: 30)) do
      assert is_list(parts |> Enum.join() |> HTML.parse())
    end
  end

  property "the nodes are the ones of the text" do
    text = string([?a..?z, ?<, ?&, ?", ?', ?\s, ?\n, ?é], min_length: 1, max_length: 5)
    attributes = member_of([[], ["id"], ["title", "id"], ["data-a", "id", "title"]])

    nodes =
      tree(text, fn node ->
        bind({member_of(~w(div b section x-a)), attributes}, fn {tag, names} ->
          {constant(tag), fixed_list(Enum.map(names, &{constant(&1), text})),
           list_of(node, max_length: 3)}
        end)
      end)

    check all(node <- nodes) do
      assert node |> html() |> HTML.parse() |> nodes() |> join() == join([node])
    end
  end

  defp html(text) when is_binary(text),
    do: text |> Engine.flat() |> IO.iodata_to_binary()

  defp html({tag, attributes, nodes}) do
    attributes = Enum.map_join(attributes, fn {name, value} -> ~s( #{name}="#{html(value)}") end)
    "<#{tag}#{attributes}>#{Enum.map_join(nodes, &html/1)}</#{tag}>"
  end

  # Two texts that are neighbors are one text in HTML.
  defp join(nodes) do
    nodes
    |> Enum.chunk_by(&is_binary/1)
    |> Enum.flat_map(fn
      [text | _] = texts when is_binary(text) -> [Enum.join(texts)]
      elements -> for {tag, attributes, nodes} <- elements, do: {tag, attributes, join(nodes)}
    end)
  end
end
