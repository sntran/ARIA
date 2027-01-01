defmodule ARIA.Template.Engine do
  @moduledoc false
  # Makes the code of a template, and the parts of its result.
  #
  # The parts of a template are texts and these values:
  #
  #   * `{:place, name, parts}` - a part that can change alone. Its name is different from
  #     the other names in the same template.
  #   * `{:list, name, places}` - the items of a loop.
  #   * `{:element, name, parts}` - a place for an element with a value in its tag. Its name
  #     is not in the names of the places in it: in a template, each place has its number.
  #   * `{:initial, value}` - a part that does not change the page.
  #   * `{:page, []}` - the place of the page in its document.
  #   * `{:id, parts}` - the `id` of the first element. It has no HTML.
  #   * `{:elements, function}` - the first part of a template that has elements. The parts
  #     after it have no elements: they are for an item of a loop, which is small, and there
  #     can be many. The function gives the parts with the elements.

  @behaviour EEx.Engine

  import ARIA.Template, only: [to_iodata: 1]

  alias ARIA.Template.HEEx
  alias ARIA.Template.Values

  def parts({:safe, [{:elements, parts} | _flat]}), do: parts.()
  def parts({:safe, parts}), do: parts
  def parts(%{__struct__: Phoenix.LiveView.Rendered} = heex), do: HEEx.parts(heex)
  def parts(list) when is_list(list), do: Enum.map(list, &parts/1)
  def parts(number) when is_integer(number), do: Integer.to_string(number)

  def parts(value) do
    String.replace(to_string(value), ["&", "<", ">", "\"", "'"], fn <<char>> -> "&##{char};" end)
  end

  # A value in text.
  def place(name, list) when is_list(list) do
    if list == [] or Enum.any?(list, &(is_list(&1) or match?({:safe, _parts}, &1))),
      do: {:list, name, items(list)},
      else: {:place, name, parts(list)}
  end

  def place(name, value) do
    case parts(value) do
      [{:initial, _value} = part] -> part
      [{:place, _name, parts}] -> {:place, name, parts}
      parts -> {:place, name, parts}
    end
  end

  # The name of an item is the `id` of its first element. When an item has none, or two
  # items have the same one, the name of each item is its number.
  defp items(list) do
    items =
      for item <- list do
        case place("1", flat_item(item)) do
          {:place, _name, parts} -> parts
          part -> [part]
        end
      end

    ids = Enum.map(items, &id/1)

    ids =
      if nil in ids or MapSet.size(MapSet.new(ids)) < length(ids),
        do: Enum.map(1..length(ids)//1, &Integer.to_string/1),
        else: ids

    Enum.zip_with(ids, items, &{:place, &1, &2})
  end

  defp flat_item({:safe, [{:elements, _parts} | flat]}), do: {:safe, flat}
  defp flat_item(item), do: item

  # Only letters, digits, `-`, and `_` stay: a name is in a marker, and a dot is between two
  # names.
  defp id([{:id, parts} | _parts]) do
    case IO.iodata_to_binary(to_iodata(parts)) do
      "" -> nil
      id -> URI.encode(id, &(&1 in ?a..?z or &1 in ?A..?Z or &1 in ?0..?9 or &1 in ~c"-_"))
    end
  end

  defp id([{:place, _name, parts} | _parts]), do: id(parts)
  defp id([text | parts]) when is_binary(text), do: if(String.trim(text) == "", do: id(parts))
  defp id(_parts), do: nil

  # A value with no places in it.
  def flat(value), do: value |> parts() |> join()

  defp join({_kind, _name, parts}), do: join(parts)
  defp join(parts) when is_list(parts), do: Enum.map(parts, &join/1)
  defp join(part), do: part

  # An element, and the values that change it.
  def element(name, parts, values) do
    if Enum.all?(values, &initial?/1), do: parts, else: {:element, name, parts}
  end

  defp initial?({:initial, _value}), do: true
  defp initial?(parts) when is_list(parts), do: Enum.any?(parts, &initial?/1)
  defp initial?(_part), do: false

  # A value in the JSON of a script. With no `<`, a text cannot end the script.
  def json({:safe, _parts} = template), do: flat(template)
  def json([{:safe, _parts} | _] = templates), do: flat(templates)
  def json(value), do: value |> JSON.encode!() |> String.replace("<", "\\u003c")

  # A condition that is not true adds nothing to the JSON.
  def json_tag(nil), do: ""
  def json_tag(value), do: json(value)

  # The name has the space in front of it.
  def attribute(_name, value) when value in [nil, false], do: ""
  def attribute(name, true), do: name

  def attribute(name, {:safe, [{:initial, value}]}),
    do: {:initial, {:safe, attribute(name, value)}}

  def attribute(name, value), do: [name, ~s(="), flat(value), ~s(")]

  def attribute_value([_name, _quote, value, _end]), do: value
  def attribute_value(_attribute), do: ""

  # The state of the engine has the code and the parts, each from the last to the first, and
  # the number of the places.
  @impl EEx.Engine
  def init(options),
    do: %{code: [], parts: [], places: 0, where: {:text, 0}, file: options[:file]}

  @impl EEx.Engine
  def handle_begin(state), do: %{state | code: [], parts: [], places: 0}

  @impl EEx.Engine
  def handle_text(state, meta, text) do
    {found, where} = Values.parse(text, state.where, meta[:line], state.file)
    Enum.reduce(found, %{state | where: where}, &add/2)
  end

  @impl EEx.Engine
  def handle_expr(state, "=", expr) do
    case Values.kind(state.where) do
      :json -> add({:json_tag, expr}, state)
      kind -> add({kind, expr}, state)
    end
  end

  def handle_expr(state, "", expr), do: %{state | code: [expr | state.code]}

  defp add(part, state) when is_binary(part) or elem(part, 0) in [:open, :close],
    do: Values.add(part, state)

  defp add({:place, expr}, state) do
    places = state.places + 1
    add({:place, Integer.to_string(places), expr}, %{state | places: places})
  end

  defp add(value, %{code: code} = state) do
    variable = Macro.var(:"part#{length(code) + 1}", __MODULE__)

    {part, value, state} =
      case value do
        {:place, name, expr} ->
          {variable, call(:place, [name, expr]), state}

        {:attribute, name, expr} ->
          {{:attribute, name, variable}, call(:attribute, [name, expr]), Values.mark(state)}

        {kind, expr} ->
          {{:value, variable}, call(kind, [expr]), Values.mark(state)}
      end

    Values.add(part, %{state | code: [quote(do: unquote(variable) = unquote(value)) | code]})
  end

  defp call(name, arguments),
    do: quote(do: unquote(__MODULE__).unquote(name)(unquote_splicing(arguments)))

  @impl EEx.Engine
  def handle_end(state), do: handle_body(state)

  @impl EEx.Engine
  def handle_body(state) do
    parts = Values.parts(state)
    flat = Values.flat(parts)
    id = first_id(flat)

    elements =
      if flat == parts,
        do: [],
        else: [elements: quote(do: fn -> unquote(id ++ Enum.map(parts, &part/1)) end)]

    quote do
      unquote_splicing(Enum.reverse(state.code))
      {:safe, unquote(elements ++ id ++ Enum.map(flat, &part/1))}
    end
  end

  defp part({:attribute, _name, variable}), do: variable
  defp part({:value, variable}), do: variable

  defp part({:element, name, parts}),
    do: call(:element, [name, Enum.map(parts, &part/1), values(parts)])

  defp part(part), do: part

  defp values(parts),
    do:
      for(
        part <- parts,
        match?({:attribute, _, _}, part) or match?({:value, _}, part),
        do: part(part)
      )

  # Finds the `id` of the first element when the template compiles. In the text, each value
  # has its number between two characters that HTML does not have.
  defp first_id(parts) do
    text =
      parts
      |> Enum.with_index()
      |> Enum.map_join(fn
        {text, _index} when is_binary(text) -> text
        {{:attribute, name, _value}, index} -> "#{name}=\"\0#{index}\0\""
        {_variable, index} -> "\0#{index}\0"
      end)

    if id = find_id(text), do: [{:id, id |> String.split("\0") |> id_parts(parts)}], else: []
  end

  @doc "The attribute `id` of the first element of an HTML text, or `nil`."
  def find_id(html) do
    regex = ~r{
      ^(?:\s|<!--.*?-->)*<[a-z][^\s>/]*
      (?:\s+(?!id[\s=])[^\s"'>/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'>]+))?)*
      \s+id\s*=\s*(?|"([^"]*)"|'([^']*)'|([^\s"'>]+))
    }isx

    with [_all, id] <- Regex.run(regex, html), do: id
  end

  # A text, a number of a value, a text, and so on.
  defp id_parts([text], _parts), do: [text]

  defp id_parts([text, index | rest], parts) do
    value =
      case Enum.at(parts, String.to_integer(index)) do
        {:attribute, _name, variable} -> call(:attribute_value, [variable])
        part -> part(part)
      end

    [text, value | id_parts(rest, parts)]
  end
end
