defmodule ARIA.Template.ValuesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ARIA.Template

  alias ARIA.Live.Changes
  alias ARIA.Template.Values

  defp html(template), do: template |> to_iodata() |> IO.iodata_to_binary()

  defp input(value), do: html(~HTML|<input a="1" disabled={value} b>|)

  test "nil and false give no attribute, and true gives an attribute with no value" do
    for value <- [nil, false], do: assert(input(value) == ~s(<input a="1" b>))
    assert input(true) == ~s(<input a="1" disabled b>)
    assert input("") == ~s(<input a="1" disabled="" b>)
    assert input(0) == ~s(<input a="1" disabled="0" b>)
  end

  test "an initial value of an attribute does not change the page" do
    page = fn value -> place("page", ~HTML|<input value={value}>|) end

    for value <- [nil, false, true, "a"] do
      assert input(initial(value)) == input(value)
      assert changes(page.(initial(value)), page.(initial("b"))) == ""
      assert changes(page.(value), page.("b")) != ""
    end
  end

  defp changes(old, new), do: IO.iodata_to_binary(Changes.changes(old, new))

  test "an attribute cannot have a place" do
    for place <- [place("stock", 1), list("rows", [])],
        do: assert_raise(ArgumentError, ~r/the attribute disabled/, fn -> input(place) end)
  end

  test "a brace in quotes, a comment, a style, or a script is a usual character" do
    for html <- [
          ~S|<a x="{a}" y='{b}'>&lbrace;</a>|,
          "<!-- > {a} --><!doctype {a}><?start {a}>",
          "<STYLE type='>'>a { b: c }</style >",
          "<script>if (a < b) { c() }</script>",
          "a < b, a <- b, </>"
        ] do
      assert values(html) == {html, []}
      assert values(html <> "{d}") == {html, ["d"]}
    end
  end

  test "a condition keeps the place in the HTML" do
    template = fn yes ->
      html(~HTML"""
      <%= if yes do %><style>a { b: c }</style>{1}<% else %>{2}<% end %>{3}
      <style><%= if yes do %>a { b: c }<% end %> d { e: f }</style>{4}
      """)
    end

    assert template.(true) ==
             "<style>a { b: c }</style>13\n<style>a { b: c } d { e: f }</style>4\n"

    assert template.(false) == "23\n<style> d { e: f }</style>4\n"
  end

  property "a value can have braces and quotes" do
    text = string([?{, ?}, ?", ?', ?\\, ?<, ?>, ?%, ?#, ?a, ?\n])
    value = one_of([text, constant(%{a: %{b: {1}}}), integer(), list_of(text, max_length: 3)])

    check all(one <- value, two <- value) do
      [one, two] = Enum.map([one, two], &inspect/1)

      assert values("<a b={#{one}} c='}'>{#{two}}</a>") ==
               {"<a c='}'></a>",
                Enum.map([one, two], &Macro.to_string(Code.string_to_quoted!(&1)))}
    end
  end

  property "a text with no brace stays as it is" do
    piece = member_of(~w(< > " ' - ! ? / = a <a <!-- --> <style> </style> <script) ++ [" ", "\n"])

    check all(pieces <- list_of(piece), text = Enum.join(pieces)) do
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
          {:value, value} -> Macro.to_string(value)
          {:attribute, " b", value} -> Macro.to_string(value)
        end
      end

    {Enum.join(texts), code}
  end

  test "an error has the line of the value" do
    for {text, line} <- [
          {"{", 3},
          {"a\n{}", 4},
          {"{# a }", 3},
          {"<a\nb={1 +}>", 4},
          {"<a>\n\n<b {c}>", 5},
          {"{1}<% a = 1 %>\n{1 2}", 4}
        ] do
      error = catch_error(compile(text))
      assert %CompileError{line: ^line} = error
      assert Exception.message(error) =~ "value"
    end
  end

  test "a value has its line" do
    text =
      "<a b={__ENV__.line} c=\"\n\" d={\"\n\" && __ENV__.line}>{\n__ENV__.line}</a>\n{__ENV__.line}"

    assert html(compile(text)) == ~s(<a b="3" c="\n" d="5">6</a>\n7\n)
  end

  # The text starts on line 3.
  defp compile(text) do
    code = "import ARIA.Template\n~HTML\"\"\"\n#{text}\n\"\"\""
    {template, _variables} = Code.eval_string(code)
    template
  end
end
