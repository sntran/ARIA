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

  @doc "The template of `~HTML` with the same values."
  def template(%{__struct__: @rendered, dynamic: values} = heex) do
    key = put_plan(heex)
    values = Enum.map(values.(false), &value/1)
    {:safe, [{:template, fn kind, values -> make(kind, key, values) end, values}]}
  end

  defp make(:parts, key, values), do: parts(elem(:persistent_term.get(key), 0), values)
  defp make(:item, key, values), do: item_parts(elem(:persistent_term.get(key), 1), values)
  defp make(:id, _key, _values), do: nil

  # An item that is only a component does not need two places.
  defp item_parts([{:place, _name}], [{:safe, [{:template, make, values}]}]),
    do: make.(:item, values)

  defp item_parts(plan, values), do: parts(plan, values)

  # Puts the values in the plan of a template.
  defp parts(plan, values) do
    {parts, []} = fill(plan, values)
    parts
  end

  defp fill(plan, values), do: Enum.map_reduce(plan, values, &fill_part/2)

  defp fill_part({:place, name}, [value | values]), do: {Engine.place(name, value), values}
  defp fill_part(:value, [value | values]), do: {Engine.flat(value), values}

  defp fill_part({:element, name, plan}, values) do
    {parts, values} = fill(plan, values)
    own = for {:value, part} <- Enum.zip(plan, parts), do: part
    {Engine.element(name, parts, own), values}
  end

  defp fill_part(text, values), do: {text, values}

  defp value(%{__struct__: @rendered} = heex), do: template(heex)

  # The items of `:for`. The name of an item is its `:key`, or the `id` of its first element.
  defp value(%{__struct__: @comprehension, entries: items, has_key?: key?} = heex) do
    plan = put_plan(heex)

    make = fn
      :id, [key | _values] when key? -> key(key)
      :id, [_number | values] -> id(make(:item, plan, values))
      kind, [_key | values] -> make(kind, plan, values)
    end

    for {key, _variables, values} <- items,
        do: {:safe, [{:template, make, [key | Enum.map(values.(%{}, false), &value/1)]}]}
  end

  defp value(%{__struct__: @component, component: module}) do
    raise ArgumentError, "the component #{inspect(module)} needs the process of a LiveView"
  end

  defp value([{:template, _make, _values}] = template), do: {:safe, template}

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
  defp rename([{:template, make, values} | tail], places),
    do: rename([make.(:parts, values) | tail], places)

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
  # keeps the two plans of a template, with the elements and with none. The number of the
  # templates is the limit for its size. The result is the key of the plans: with only this
  # key, it is fast to compare two templates.
  defp put_plan(%{static: texts, fingerprint: fingerprint}) do
    key = {__MODULE__, fingerprint}
    if !:persistent_term.get(key, nil), do: :persistent_term.put(key, make_plan(texts))
    key
  end

  # The texts, and the kind of each value between them.
  defp make_plan(texts) do
    {state, _where} =
      texts
      |> Enum.intersperse(:value)
      |> Enum.reduce({%{parts: [], places: 0}, {:text, 0}}, fn
        :value, {state, where} ->
          {value(Values.kind(where), state), where}

        # In these texts, `{{` is usual text.
        text, {state, where} ->
          {found, where} = text |> String.replace("{{", "\0") |> Values.parse(where, 1, "")
          {Enum.reduce(found, state, &Values.add/2), where}
      end)

    plan = state |> Values.parts() |> texts()
    {plan, Values.flat(plan)}
  end

  defp texts(plan) do
    Enum.map(plan, fn
      text when is_binary(text) -> String.replace(text, "\0", "{{")
      {:element, name, plan} -> {:element, name, texts(plan)}
      part -> part
    end)
  end

  defp value(:place, state) do
    places = state.places + 1
    Values.add({:place, Integer.to_string(places)}, %{state | places: places})
  end

  # LiveView made HTML of each value.
  defp value(_kind, state), do: Values.add(:value, Values.mark(state))
end
