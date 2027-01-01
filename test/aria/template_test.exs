defmodule ARIA.TemplateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template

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

    assert html(~HTML|{{:atom}} {{1.5}} {{raw "<b>"}} {{title "a & b"}}|) ==
             "atom 1.5 <b> a &#38; b"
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

  property "a name of a place cannot add a tag" do
    check all(name <- string(:printable, min_length: 1), max_runs: 50) do
      [old, new] = for value <- 1..2, do: place(name <> ~s("><b>), value)
      refute IO.iodata_to_binary(Changes.changes(old, new)) =~ "<b>"
    end
  end

  property "the changes make the new page from the old page" do
    check all(old <- page(), new <- page(), max_runs: 300) do
      assert Patch.apply(html(old), Changes.changes(old, new)) == html(new)
      assert Patch.apply(html(old), Changes.changes_since(Changes.version(old), new)) == html(new)
      assert IO.iodata_to_binary(Changes.changes(new, new)) == ""
      assert IO.iodata_to_binary(Changes.changes_since(Changes.version(new), new)) == ""
    end
  end

  property "one place that is different changes no other place" do
    check all(page <- page(), stock <- integer(3..9)) do
      {:place, "page", [title, {:list, "rows", rows}, error]} = page

      for {{:place, name, [text, {:place, stock_name, _old}]}, index} <- Enum.with_index(rows) do
        row = place(name, {:safe, [text, place(stock_name, stock)]})
        rows = list("rows", List.replace_at(rows, index, row))
        change = Changes.changes(page, place("page", {:safe, [title, rows, error]}))

        assert IO.iodata_to_binary(change) ==
                 ~s(<template for="#{stock_name}"><?start name="#{stock_name}">#{stock}<?end></template>)
      end
    end
  end

  test "an initial value and a title do not change the page" do
    [old, new] =
      for text <- ["a", "b"], do: place("page", ~HTML|{{initial text}}{{title text}}|)

    [{:place, _, old_parts}, {:place, _, new_parts}] = [old, new]
    assert Changes.shape_hash({:safe, old_parts}) == Changes.shape_hash({:safe, new_parts})
    assert Changes.changes(place("page", initial("a")), place("page", initial("b"))) == []
    assert Changes.title(~HTML|<title>{{title "a"}}</title>|) == "a"
    assert Changes.title(~HTML|<title>a</title>|) == nil
  end

  test "a list has only places, and a text of a page of a different application is new" do
    assert_raise FunctionClauseError, fn -> list("rows", ["text"]) end
    page = place("page", 1)
    all = ~s(<template for="page"><?start name="page">1<?end></template>)

    for version <- ["", "1.2"],
        do: assert(html({:safe, Changes.changes_since(version, page)}) == all)
  end

  # A page with a list of rows, in each sequence, and a place in each row.
  defp page do
    row =
      gen all(id <- integer(1..6), text <- member_of(["a", "b"]), count <- integer(1..2)) do
        place("row-#{id}", {:safe, [text, place("stock-#{id}", count)]})
      end

    gen all(
          rows <- list_of(row, max_length: 8),
          title <- frequency([{9, constant("a")}, {1, constant("b")}]),
          error <- member_of(["", "bad"])
        ) do
      rows = list("rows", Enum.uniq_by(rows, &elem(&1, 1)))
      place("page", {:safe, [title, rows, place("error", error)]})
    end
  end
end
