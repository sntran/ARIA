defmodule ARIA.Template.Values do
  @moduledoc false
  # Finds the values `{{value}}` in the text of a template. EEx gives the text between its
  # tags in parts: `where` is the place in the HTML at the end of a part.

  # A value in text is a place: the browser can change it alone. The other values are not:
  #
  #   * in quotes, and in an element that has only text, such as `<textarea>`;
  #   * in a shadow root: a change of the page does not find it;
  #   * in `<svg>` and `<math>`: a template for a change makes elements of HTML.
  @no_places ["template", "svg", "math"]
  @only_text ["title", "textarea", "noscript", "iframe", "noembed", "noframes", "xmp"]
  @no_values ["script", "style"]

  @typedoc """
  The place in the HTML: in text, in the tag of an element, in the quotes of an attribute,
  in an element that has only text, or before a text that ends a comment or the content of
  a script. `open` is the number of the open elements that have no places.
  """
  @type where ::
          {:text, open :: non_neg_integer()}
          | {:tag, name :: String.t(), open :: non_neg_integer()}
          | {:quotes, String.t(), where()}
          | {:only_text, name :: String.t(), open :: non_neg_integer()}
          | {:until, String.t(), open :: non_neg_integer()}

  @typedoc "A text, a value with its kind, or an attribute that is only a value."
  @type part :: String.t() | {kind(), Macro.t()} | {:attribute, name :: String.t(), Macro.t()}
  @type kind :: :place | :flat

  @spec parse(String.t(), where(), pos_integer(), String.t()) :: {[part()], where()}
  def parse(text, where, line, file), do: parse(text, where, line, file, [])

  @doc "The kind of a value at this place."
  @spec kind(where()) :: kind()
  def kind({:text, 0}), do: :place
  def kind(_where), do: :flat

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

  defp next({:text, _open}), do: ~r/<!--|<[!?]|<\/?[a-z][^\s\/>{]*|\{\{/i
  defp next({:tag, _name, _open}), do: ~r/["'>]|\{\{/
  defp next({:quotes, "\"", _tag}), do: ~r/"|\{\{/
  defp next({:quotes, "'", _tag}), do: ~r/'|\{\{/
  defp next({:only_text, name, _open}), do: Regex.compile!("</#{name}|\\{\\{", "i")
  defp next({:until, text, _open}), do: Regex.compile!(Regex.escape(text), "i")

  # `name={{value}}`
  defp step({:tag, _name, _open} = tag, before, "{{", rest, line, file) do
    {before, name} = name(before) || error("in a tag, a value needs a name and =", line, file)
    {value, rest, line} = value(rest, line, file)
    if rest =~ ~r/^[^\s\/>]/, do: error("a value with more text needs quotes", line, file)
    {[before, {:attribute, name, value}], tag, rest, line}
  end

  # `name="{{value}}"`, or quotes with more text after the value
  defp step({:tag, _name, _open} = tag, before, token, "{{" <> text = rest, line, file)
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
    {[before, {kind(where), value}], where, rest, line}
  end

  defp step(where, before, token, rest, line, _file),
    do: {[before <> token], where(where, token, before), rest, line}

  defp where({:text, open}, "<!--", _before), do: {:until, "-->", open}
  defp where({:text, open}, token, _before) when token in ["<!", "<?"], do: {:until, ">", open}
  defp where({:text, open}, "<" <> name, _before), do: {:tag, String.downcase(name), open}
  defp where({:tag, name, open}, ">", before), do: content(name, open, before)
  defp where({:tag, _name, _open} = tag, token, _before), do: {:quotes, token, tag}
  defp where({:quotes, _token, tag}, _end, _before), do: tag
  defp where({:only_text, _name, open}, _end, _before), do: {:tag, "", open}
  defp where({:until, _text, open}, _end, _before), do: {:text, open}

  # The place after the tag of an element. `<svg/>` has no content.
  defp content(name, open, _before) when name in @no_values, do: {:until, "</" <> name, open}
  defp content(name, open, _before) when name in @only_text, do: {:only_text, name, open}

  defp content(name, open, before) when name in @no_places do
    if name != "template" and String.ends_with?(before, "/"),
      do: {:text, open},
      else: {:text, open + 1}
  end

  defp content("/" <> name, open, _before) when name in @no_places, do: {:text, max(open - 1, 0)}
  defp content(_name, open, _before), do: {:text, open}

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
