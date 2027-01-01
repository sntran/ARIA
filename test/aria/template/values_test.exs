defmodule ARIA.Template.ValuesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template

  alias ARIA.Live.Changes
  alias ARIA.Template.Values

  defp html(template), do: template |> to_iodata() |> IO.iodata_to_binary()

  defp input(value), do: html(~HTML|<input a="1" disabled="{{value}}" b>|)

  test "an attribute that is only a value can go away" do
    for value <- [nil, false], do: assert(input(value) == ~s(<input a="1" b>))
    assert input(true) == ~s(<input a="1" disabled b>)
    assert input("") == ~s(<input a="1" disabled="" b>)
    assert input(0) == ~s(<input a="1" disabled="0" b>)

    for {value, html} <- [{nil, "<a>"}, {true, "<a b>"}, {"c", ~s(<a b="c">)}] do
      assert html(~HTML|<a b='{{value}}'>|) == html
      assert html(~HTML|<a b={{value}}>|) == html
      assert html(~HTML|<a b = "{{value}}">|) == html
    end
  end

  test "an attribute can have texts and values" do
    {one, two} = {"1\"", nil}
    assert html(~HTML|<a b="{{one}} c {{two}}">|) == ~s(<a b="1&#34; c ">)
    assert html(~HTML|<a b='c{{one}}'>|) == ~s(<a b='c1&#34;'>)
    assert html(~HTML|<a b=" {{two}}" c="{{one}}<%= one %>">|) == ~s(<a b=" " c="1&#34;1&#34;">)
  end

  test "an initial value of an attribute does not change the page" do
    page = fn value -> place("page", ~HTML|<input value="{{value}}">|) end

    for value <- [nil, false, true, "a"] do
      assert input(initial(value)) == input(value)
      assert changes(page.(initial(value)), page.(initial("b"))) == ""
      assert changes(page.(value), page.("b")) != ""
    end
  end

  defp changes(old, new), do: IO.iodata_to_binary(Changes.changes(old, new))

  test "an attribute cannot have a place" do
    for place <- [place("stock", 1), list("rows", [])] do
      assert_raise ArgumentError, ~r/stock|rows/, fn -> input(place) end
      assert_raise ArgumentError, ~r/stock|rows/, fn -> html(~HTML|<a b="c {{place}}">|) end
    end
  end

  test "a comment, a style, and a script have no values, and one brace is a usual character" do
    for html <- [
          ~S|<a x="{a}" y='{b}' {c}>{d} }} {&lbrace;e}}</a>|,
          "<!-- > {{a}} --><!doctype {{a}}><?start {{a}}>",
          "<STYLE type='>'>a { b: c } {{d}}</style >",
          "<script>if (a < b) {{ c() }}</script>",
          "a < b, a <- b, </>"
        ] do
      assert values(html) == {html, []}
      assert values(html <> "{{d}}") == {html, ["d"]}
    end
  end

  test "a condition keeps the place in the HTML" do
    template = fn yes ->
      html(~HTML"""
      <%= if yes do %><style>a {{b}}</style>{{1}}<% else %>{{2}}<% end %>{{3}}
      <style><%= if yes do %>a {{b}}<% end %> d {{e}}</style>{{4}}
      """)
    end

    assert template.(true) == "<style>a {{b}}</style>13\n<style>a {{b}} d {{e}}</style>4\n"
    assert template.(false) == "23\n<style> d {{e}}</style>4\n"
  end

  property "a value can have braces and quotes" do
    text = string([?{, ?}, ?", ?', ?\\, ?<, ?>, ?%, ?#, ?a, ?\n])
    value = one_of([text, constant(%{a: %{b: {1}}}), integer(), list_of(text, max_length: 3)])

    check all(one <- value, two <- value, space <- member_of(["", " ", "\n"])) do
      [one, two] = Enum.map([one, two], &inspect/1)
      code = Enum.map([one, one, one, two], &Macro.to_string(Code.string_to_quoted!(&1)))
      value = "{{#{space}#{one}#{space}}}"

      assert values(~s(<a b="#{value}" b=#{value} c='}}#{value}'>{{#{two}}}</a>)) ==
               {"<a c='}}'></a>", code}
    end
  end

  property "a text with no value stays as it is" do
    piece =
      member_of(
        ~w(< > " ' - ! ? / = { } }} a <a <!-- --> <style> </style> <script) ++ [" ", "\n"]
      )

    check all(
            pieces <- list_of(piece),
            text = pieces |> Enum.join() |> String.replace(~r/\{+/, "{")
          ) do
      assert values(text) == {text, []}
    end
  end

  # The text with no values, and the code of each value.
  defp values(text) do
    {parts, _where} = Values.parse(text, :text, 1, "file")
    {texts, values} = Enum.split_with(parts, &is_binary/1)

    code =
      for value <- values do
        case value do
          {kind, value} when kind in [:value, :quoted] -> Macro.to_string(value)
          {:attribute, " b", value} -> Macro.to_string(value)
        end
      end

    {Enum.join(texts), code}
  end

  test "an error has the line of the value" do
    for {text, line} <- [
          {"{{", 3},
          {"{{a}", 3},
          {"a\n{{}}", 4},
          {"{{# a }}", 3},
          {"<a\nb=\"{{1 +}}\">", 4},
          {"<a>\n\n<b {{c}}>", 5},
          {"<h{{1}}>", 3},
          {"<a\nb={{1}}2>", 4},
          {"<a b={{1}}{{2}}>", 3},
          {"{{1}}<% a = 1 %>\n{{1 2}}", 4}
        ] do
      error = catch_error(compile(text))
      assert %CompileError{line: ^line} = error
      assert Exception.message(error) =~ "value"
    end
  end

  test "a value has its line" do
    text =
      ~S(<a b="{{__ENV__.line}}" c="N{{__ENV__.line}}" d={{"N" && __ENV__.line}}>) <>
        "{{N__ENV__.line}}</a>N{{__ENV__.line}}"

    text = String.replace(text, "N", "\n")
    assert html(compile(text)) == ~s(<a b="3" c="\n4" d="5">6</a>\n7\n)
  end

  # The text starts on line 3.
  defp compile(text) do
    code = "import ARIA.Template\n~HTML\"\"\"\n#{text}\n\"\"\""
    {template, _variables} = Code.eval_string(code)
    template
  end
end
