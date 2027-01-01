defmodule ARIA.Template.HEEx do
  @moduledoc false
  # Reads the result of `~H`, a template of Phoenix LiveView, as the parts of a template: see
  # `ARIA.Template.Engine`. The result has the fixed texts, and the values between them.
  #
  # The library has no dependency on LiveView. Only the names of its structs are here, and
  # the tests find a version that has different ones.

  import ARIA.Template, only: [to_iodata: 1]

  alias ARIA.Template.Engine
  alias ARIA.Template.Values

  @rendered Phoenix.LiveView.Rendered
  @comprehension Phoenix.LiveView.Comprehension
  @component Phoenix.LiveView.Component

  def parts(%{__struct__: @rendered, dynamic: values} = template),
    do: template |> texts() |> parts(values.(false), 0)

  # A text, and the value after it. The last text has no value.
  defp parts([{text, nil}], [], _places), do: text(text, [])

  defp parts([{text, :flat} | texts], [value | values], places),
    do: text(text, [Engine.flat(value(value)) | parts(texts, values, places)])

  defp parts([{text, :place} | texts], [value | values], places) do
    place = Engine.place(Integer.to_string(places + 1), value(value))
    text(text, [place | parts(texts, values, places + 1)])
  end

  defp text("", parts), do: parts
  defp text(text, parts), do: [text | parts]

  defp value(%{__struct__: @rendered} = template), do: template

  # The items of `:for`. The name of an item is its `:key`, or the `id` of its first element.
  defp value(%{__struct__: @comprehension, entries: items, has_key?: key?} = template) do
    texts = texts(template)

    for {key, _variables, values} <- items do
      # An item that is only a component does not need two places.
      parts =
        case parts(texts, values.(%{}, false), 0) do
          [{:place, _name, parts}] -> List.wrap(parts)
          parts -> parts
        end

      {:safe, [{:id, if(key?, do: key(key), else: id(parts))} | parts]}
    end
  end

  defp value(%{__struct__: @component, component: module}) do
    raise ArgumentError, "the component #{inspect(module)} needs the process of a LiveView"
  end

  # A text of `Phoenix.HTML`. A template of `~HTML` in it keeps its places.
  defp value(html) do
    if parts?(html) do
      {html, _places} = rename(html, 0)
      {:safe, html}
    else
      {:safe, IO.iodata_to_binary(html)}
    end
  end

  defp key(key) when is_binary(key), do: key
  defp key(key), do: inspect(key)

  defp id(parts), do: parts |> to_iodata() |> IO.iodata_to_binary() |> Engine.find_id() || ""

  defp parts?([head | tail]), do: parts?(head) or parts?(tail)
  defp parts?(part), do: is_tuple(part)

  # Two templates can be in one value: the places get new names.
  defp rename([head | tail], places) do
    {head, places} = rename(head, places)
    {tail, places} = rename(tail, places)
    {[head | List.wrap(tail)], places}
  end

  defp rename({kind, _name, parts}, places),
    do: {{kind, Integer.to_string(places + 1), parts}, places + 1}

  defp rename(byte, places) when is_integer(byte), do: {<<byte>>, places}
  defp rename(part, places), do: {part, places}

  # The texts of a template do not change: its fingerprint is their name. A persistent term
  # keeps them. The number of the templates is the limit for its size.
  defp texts(%{static: texts, fingerprint: fingerprint}) do
    key = {__MODULE__, fingerprint}

    with nil <- :persistent_term.get(key, nil) do
      kinds = kinds(texts)
      :persistent_term.put(key, kinds)
      kinds
    end
  end

  # Each text, with the kind of the value after it. In these texts, `{{` is usual text.
  defp kinds(texts) do
    {kinds, _where} =
      Enum.map_reduce(texts, {:text, 0}, fn text, where ->
        {_parts, where} = text |> String.replace("{{", "  ") |> Values.parse(where, 1, "")
        {{text, Values.kind(where)}, where}
      end)

    List.update_at(kinds, -1, fn {text, _kind} -> {text, nil} end)
  end
end
