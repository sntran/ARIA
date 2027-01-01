defmodule ARIA.Template.Values do
  @moduledoc false
  # Finds the values `{value}` and `name={value}` in the text of a template. EEx gives the
  # text between its tags in parts: `where` is the place in the HTML at the end of a part.

  @typedoc """
  The place in the HTML: in text, in the tag of an element, or before a text that ends
  a quote, a comment, or the content of a script.
  """
  @type where :: :text | {:tag, name :: String.t()} | {:until, String.t(), where()}

  @type part :: String.t() | {:value, Macro.t()} | {:attribute, name :: String.t(), Macro.t()}

  @spec parse(String.t(), where(), pos_integer(), String.t()) :: {[part()], where()}
  def parse(text, where, line, file), do: parse(text, where, line, file, [])

  defp parse(text, where, line, file, parts) do
    case Regex.split(next(where), text, include_captures: true, parts: 2) do
      [text] ->
        {Enum.reverse([text | parts]), where}

      [before, "{", rest] when where == :text ->
        {value, rest, line} = value(rest, line + lines(before), file)
        parse(rest, where, line, file, [{:value, value}, before | parts])

      [before, "{", rest] ->
        line = line + lines(before)
        {before, name} = attribute(before, line, file)
        {value, rest, line} = value(rest, line, file)
        parse(rest, where, line, file, [{:attribute, name, value}, before | parts])

      [before, token, rest] ->
        text = before <> token
        parse(rest, where(where, token), line + lines(text), file, [text | parts])
    end
  end

  defp next(:text), do: ~r/<!--|<[!?]|<\/?[a-z][^\s\/>]*|\{/i
  defp next({:tag, _name}), do: ~r/["'>{]/
  defp next({:until, text, _where}), do: Regex.compile!(Regex.escape(text), "i")

  defp where(:text, "<!--"), do: {:until, "-->", :text}
  defp where(:text, token) when token in ["<!", "<?"], do: {:until, ">", :text}
  defp where(:text, "<" <> name), do: {:tag, String.downcase(name)}

  defp where({:tag, name}, ">") when name in ["script", "style"],
    do: {:until, "</" <> name, :text}

  defp where({:tag, _name}, ">"), do: :text
  defp where({:tag, _name} = tag, quote), do: {:until, quote, tag}
  defp where({:until, _text, where}, _token), do: where

  defp attribute(before, line, file) do
    case Regex.run(~r/^(.*?)(\s[^\s"'<>\/=]+)=$/s, before) do
      [_all, before, name] -> {before, name}
      nil -> error("in a tag, write a value as name={value}", line, file)
    end
  end

  # The value ends at the first brace that makes a correct expression: a text or a map in
  # the value can have braces.
  defp value(text, line, file) do
    found =
      Enum.find_value(:binary.matches(text, "}"), fn {at, 1} ->
        <<code::binary-size(^at), "}", rest::binary>> = text

        case Code.string_to_quoted(code, line: line, file: file, emit_warnings: false) do
          {:ok, {:__block__, _meta, []}} -> nil
          {:ok, value} -> {value, rest, line + lines(code)}
          {:error, _reason} -> nil
        end
      end)

    found || error("no } ends a correct value. For the character, write &lbrace;", line, file)
  end

  defp error(text, line, file), do: raise(CompileError, description: text, line: line, file: file)

  defp lines(text), do: length(:binary.matches(text, "\n"))
end
