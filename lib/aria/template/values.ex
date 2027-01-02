defmodule ARIA.Template.Values do
  @moduledoc false
  # Finds the values `{{value}}` in the text of a template. EEx gives the text between its
  # tags in parts: `where` is the place in the HTML at the end of a part.

  # A value in text is a place: the browser can change it alone. For a value in a different
  # place, the smallest element around it is the place:
  #
  #   * the element of an attribute, and an element that has only text, such as `<title>`;
  #   * the element that has the shadow root: a change of the page does not find the values
  #     in it, and an element gets only one shadow root;
  #   * all of `<svg>` or `<math>`: a template for a change makes elements of HTML.
  @no_places ["template", "svg", "math"]
  @only_text ["title", "textarea", "noscript", "iframe", "noembed", "noframes", "xmp"]
  @no_values ["script", "style"]
  @empty ~w(area base br col embed hr img input link meta source track wbr)

  # No marker can be around these elements. `<template>` is a part of its parent.
  @no_marker ["html", "head", "body", "template"]

  # A script with this type has data.
  @json ~r/^(application\/([\w.-]+\+)?json|importmap|speculationrules)$/i

  @typedoc """
  The place in the HTML: in text, in the tag of an element, in the quotes of an attribute,
  in an element that has only text, in the JSON of a script (`quotes` tells if it is in a text
  of the JSON), or before a text that ends a comment or the content of a script. `open` is
  the number of the open elements that have no places.
  """
  @type where ::
          {:text, open :: non_neg_integer()}
          | {:tag, name :: String.t(), open :: non_neg_integer()}
          | {:quotes, String.t(), where()}
          | {:only_text, name :: String.t(), open :: non_neg_integer()}
          | {:json, quotes :: boolean(), open :: non_neg_integer()}
          | {:until, String.t(), open :: non_neg_integer()}

  @typedoc """
  A text, a value with its kind, an attribute that is only a value, the number of the lines
  in the code of the value before it, or the start or the end of an element.
  """
  @type part ::
          String.t()
          | {kind(), Macro.t()}
          | {:attribute, name :: String.t(), Macro.t()}
          | {:lines, pos_integer()}
          | {:open, name :: String.t(), value? :: boolean()}
          | {:close, name :: String.t()}
  @type kind :: :place | :flat | :json

  @spec parse(String.t(), where(), pos_integer(), String.t()) :: {[part()], where()}
  def parse(text, where, line, file), do: parse(text, where, line, file, [])

  @doc "The kind of a value at this place."
  @spec kind(where()) :: kind()
  def kind({:text, 0}), do: :place
  def kind({:json, _quotes, _open}), do: :json
  def kind(_where), do: :flat

  @doc """
  Adds a part to the parts of a template, which are from the last to the first. An element
  with a value becomes `{:element, name, parts}` at its end.
  """
  def add("", state), do: state
  def add({:lines, _number}, state), do: state

  def add(text, %{parts: [before | parts]} = state) when is_binary(text) and is_binary(before),
    do: %{state | parts: [before <> text | parts]}

  def add({:close, name}, state) do
    case Enum.split_while(state.parts, &(not match?({:open, ^name, _value?}, &1))) do
      {_parts, []} ->
        state

      {inside, [{:open, _name, value?} | before]} ->
        # An element in this one can have no end, such as `<li>`.
        value? = value? or Enum.any?(inside, &match?({:open, _name, true}, &1))
        close(name, value?, Enum.reverse(inside), %{state | parts: before})
    end
  end

  def add(part, state), do: %{state | parts: [part | state.parts]}

  @doc "Tells the element around a value that it has one."
  def mark(state) do
    {inside, around} = Enum.split_while(state.parts, &(not match?({:open, _, _}, &1)))

    case around do
      [{:open, name, _value?} | before] ->
        %{state | parts: inside ++ [{:open, name, true} | before]}

      [] ->
        state
    end
  end

  defp close(name, true, inside, state) do
    # `<table><tr>` has no `<tbody>`: the browser adds it, and the two markers are then in
    # different elements.
    if name in ["tr", "col"] and match?({:open, "table", _}, Enum.find(state.parts, &open?/1)) do
      close(name, false, inside, mark(state))
    else
      places = state.places + 1
      element = {:element, Integer.to_string(places), join(inside)}
      add(element, %{state | places: places})
    end
  end

  defp close(_name, false, inside, state),
    do: inside |> Enum.reject(&open?/1) |> Enum.reduce(state, &add/2)

  defp open?(part), do: match?({:open, _name, _value?}, part)

  defp join(parts), do: Enum.reverse(close("", false, parts, %{parts: []}).parts)

  @doc """
  The parts from the first to the last. A template is always in a place, thus a template
  that is only one element does not need a second one.
  """
  def parts(%{parts: parts}) do
    parts = parts |> Enum.reverse() |> join()

    case Enum.reject(parts, &(is_binary(&1) and String.trim(&1) == "")) do
      [{:element, _name, inside} = element] ->
        join(Enum.flat_map(parts, &if(&1 == element, do: inside, else: [&1])))

      _parts ->
        parts
    end
  end

  @doc "The parts with no elements."
  def flat(parts) do
    parts
    |> Enum.flat_map(fn
      {:element, _name, inside} -> flat(inside)
      part -> [part]
    end)
    |> join()
  end

  defp parse(text, where, line, file, parts) do
    case Regex.split(next(where), text, include_captures: true, parts: 2) do
      [text] ->
        {Enum.reverse([text | parts]), where}

      [before, token, rest] ->
        line = line + lines(before)
        {found, where, rest, next} = step(where, before, token, rest, line, file)
        found = if next > line, do: found ++ [{:lines, next - line}], else: found
        parse(rest, where, next, file, Enum.reverse(found, parts))
    end
  end

  defp next({:text, _open}), do: ~r/<!--|<[!?]|<\/?[a-z][^\s\/>{]*|\{\{/i
  defp next({:tag, _name, _open}), do: ~r/["'>]|\{\{/
  defp next({:quotes, "\"", _tag}), do: ~r/"|\{\{/
  defp next({:quotes, "'", _tag}), do: ~r/'|\{\{/
  defp next({:only_text, name, _open}), do: Regex.compile!("</#{name}|\\{\\{", "i")
  defp next({:json, false, _open}), do: ~r/<\/script|"|\{\{/i
  defp next({:json, true, _open}), do: ~r/<\/script|\\.|"|\{\{/is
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

  defp step({:json, true, _open}, _before, "{{", _rest, line, file),
    do: error("in JSON, write a value with no quotes around it: {{value}} adds them", line, file)

  defp step(where, before, "{{", rest, line, file) do
    {value, rest, line} = value(rest, line, file)
    {[before, {kind(where), value}], where, rest, line}
  end

  defp step(where, before, token, rest, line, _file) do
    next = where(where, token, before)

    parts =
      case {where, next} do
        {{:text, 0}, {:tag, "/" <> _name, 0}} -> [before <> token]
        {{:text, 0}, {:tag, name, 0}} when name in @no_marker -> [before <> token]
        {{:text, 0}, {:tag, name, 0}} -> [before, {:open, name, false}, token]
        {{:tag, "/" <> name, _open}, {:text, 0}} -> [before <> token, {:close, name}]
        {{:tag, name, 0}, {:text, 0}} when name in @empty -> [before <> token, {:close, name}]
        # `<svg/>`
        {{:tag, name, 0}, {:text, 0}} when name in @no_places -> [before <> token, {:close, name}]
        _other -> [before <> token]
      end

    {parts, next, rest, line}
  end

  defp where({:text, open}, "<!--", _before), do: {:until, "-->", open}
  defp where({:text, open}, token, _before) when token in ["<!", "<?"], do: {:until, ">", open}
  defp where({:text, open}, "<" <> name, _before), do: {:tag, String.downcase(name), open}
  defp where({:tag, name, open}, ">", before), do: content(name, open, before)
  defp where({:tag, _name, _open} = tag, token, _before), do: {:quotes, token, tag}

  defp where({:quotes, _token, {:tag, "script", open} = tag}, _end, value),
    do: if(value =~ @json, do: {:tag, "json", open}, else: tag)

  defp where({:quotes, _token, tag}, _end, _before), do: tag
  defp where({:only_text, name, open}, _end, _before), do: {:tag, "/" <> name, open}
  defp where({:json, quotes, open}, "\"", _before), do: {:json, not quotes, open}
  defp where({:json, _quotes, _open} = json, "\\" <> _, _before), do: json
  defp where({:json, _quotes, open}, _end, _before), do: {:tag, "/script", open}
  defp where({:until, "</" <> name, open}, _end, _before), do: {:tag, "/" <> name, open}
  defp where({:until, _text, open}, _end, _before), do: {:text, open}

  # The place after the tag of an element. `<svg/>` has no content.
  defp content("json", open, _before), do: {:json, false, open}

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
