defmodule ARIA.Template.Values do
  @moduledoc false
  # Finds the values `{{value}}` in the text of a template. EEx gives the text between its
  # tags in parts: `where` is the place in the HTML at the end of a part.

  @typedoc """
  The place in the HTML: in text, in the tag of an element, in the quotes of an attribute,
  or before a text that ends a comment or the content of a script.
  """
  @type where ::
          :text
          | {:tag, name :: String.t()}
          | {:quotes, String.t(), where()}
          | {:until, String.t()}

  @typedoc "A text, a value in text or in quotes, or an attribute that is only a value."
  @type part ::
          String.t()
          | {:value, Macro.t()}
          | {:quoted, Macro.t()}
          | {:attribute, name :: String.t(), Macro.t()}

  @spec parse(String.t(), where(), pos_integer(), String.t()) :: {[part()], where()}
  def parse(text, where, line, file), do: parse(text, where, line, file, [])

  defp parse(text, where, line, file, parts) do
    case Regex.split(next(where), text, include_captures: true, parts: 2) do
      [text] ->
        {Enum.reverse([text | parts]), where}

      [before, token, rest] ->
        line = line + lines(before)
        {found, where, rest, line} = step(where, before, token, rest, line, file)
        parse(rest, where, line, file, Enum.reverse(found, parts))
    end
  end

  defp next(:text), do: ~r/<!--|<[!?]|<\/?[a-z][^\s\/>{]*|\{\{/i
  defp next({:tag, _name}), do: ~r/["'>]|\{\{/
  defp next({:quotes, "\"", _tag}), do: ~r/"|\{\{/
  defp next({:quotes, "'", _tag}), do: ~r/'|\{\{/
  defp next({:until, text}), do: Regex.compile!(Regex.escape(text), "i")

  # `name={{value}}`
  defp step({:tag, _name} = tag, before, "{{", rest, line, file) do
    {before, name} = name(before) || error("in a tag, a value needs a name and =", line, file)
    {value, rest, line} = value(rest, line, file)
    if rest =~ ~r/^[^\s\/>]/, do: error("a value with more text needs quotes", line, file)
    {[before, {:attribute, name, value}], tag, rest, line}
  end

  # `name="{{value}}"`, or quotes with more text after the value
  defp step({:tag, _name} = tag, before, token, "{{" <> text = rest, line, file)
       when token in ["\"", "'"] do
    with {before, name} <- name(before),
         {value, <<^token::binary-size(1), rest::binary>>, line} <- value(text, line, file) do
      {[before, {:attribute, name, value}], tag, rest, line}
    else
      _more -> {[before <> token], {:quotes, token, tag}, rest, line}
    end
  end

  defp step(where, before, "{{", rest, line, file) do
    {value, rest, line} = value(rest, line, file)
    {[before, {if(where == :text, do: :value, else: :quoted), value}], where, rest, line}
  end

  defp step(where, before, token, rest, line, _file),
    do: {[before <> token], where(where, token), rest, line}

  defp where(:text, "<!--"), do: {:until, "-->"}
  defp where(:text, token) when token in ["<!", "<?"], do: {:until, ">"}
  defp where(:text, "<" <> name), do: {:tag, String.downcase(name)}
  defp where({:tag, name}, ">") when name in ["script", "style"], do: {:until, "</" <> name}
  defp where({:tag, _name}, ">"), do: :text
  defp where({:tag, _name} = tag, token), do: {:quotes, token, tag}
  defp where({:quotes, _token, tag}, _end), do: tag
  defp where({:until, _text}, _end), do: :text

  # The name of the attribute has the space in front of it.
  defp name(before) do
    case Regex.run(~r/^(.*?)(\s[^\s"'<>\/=]+)\s*=\s*$/s, before) do
      [_all, before, name] -> {before, name}
      nil -> nil
    end
  end

  # The value ends at the first `}}` that makes a correct expression: a text or a map in
  # the value can have braces.
  defp value(text, line, file) do
    found =
      Enum.find_value(Regex.scan(~r/\}(?=\})/, text, return: :index), fn [{at, 1}] ->
        <<code::binary-size(^at), "}}", rest::binary>> = text

        case Code.string_to_quoted(code, line: line, file: file, emit_warnings: false) do
          {:ok, {:__block__, _meta, []}} -> nil
          {:ok, value} -> {value, rest, line + lines(code)}
          {:error, _reason} -> nil
        end
      end)

    found || error("no }} ends a correct value. For the text {{, write {&lbrace;", line, file)
  end

  defp error(text, line, file), do: raise(CompileError, description: text, line: line, file: file)

  defp lines(text), do: length(:binary.matches(text, "\n"))
end
