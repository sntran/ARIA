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
    do: template |> plan() |> elem(0) |> parts(values.(false))

  # An item of a loop has no elements. An item that is only a component does not need two
  # places.
  defp item_parts([{:place, _name}], [%{__struct__: @rendered, dynamic: values} = component]),
    do: component |> plan() |> elem(1) |> item_parts(values.(false))

  defp item_parts(plan, values), do: parts(plan, values)

  # Puts the values in the plan of a template.
  defp parts(plan, values) do
    {parts, []} = fill(plan, values)
    parts
  end

  defp fill(plan, values), do: Enum.map_reduce(plan, values, &fill_part/2)

  defp fill_part({:place, name}, [value | values]), do: {Engine.place(name, value(value)), values}
  defp fill_part(:value, [value | values]), do: {Engine.flat(value(value)), values}

  defp fill_part({:element, name, plan}, values) do
    {parts, values} = fill(plan, values)
    own = for {:value, part} <- Enum.zip(plan, parts), do: part
    {Engine.element(name, parts, own), values}
  end

  defp fill_part(text, values), do: {text, values}

  defp value(%{__struct__: @rendered} = template), do: template

  # The items of `:for`. The name of an item is its `:key`, or the `id` of its first element.
  defp value(%{__struct__: @comprehension, entries: items, has_key?: key?} = template) do
    {_elements, plan} = plan(template)

    for {key, _variables, values} <- items do
      parts = item_parts(plan, values.(%{}, false))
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
  defp rename([{:elements, parts} | _flat], places), do: rename(parts.(), places)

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
  # templates is the limit for its size.
  defp plan(%{static: texts, fingerprint: fingerprint}) do
    key = {__MODULE__, fingerprint}

    with nil <- :persistent_term.get(key, nil) do
      plan = make_plan(texts)
      :persistent_term.put(key, plan)
      plan
    end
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
