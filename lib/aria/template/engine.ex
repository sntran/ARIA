defmodule ARIA.Template.Engine do
  @moduledoc false
  # Makes the code of a template, and the parts of its result.
  #
  # A template is `{:template, make, values}`: the values of its expressions, and a function
  # that makes the parts from them. Two templates with the same values have the same parts.
  #
  #   * `make.(:parts, values)` gives all the parts.
  #   * `make.(:item, values)` gives the parts with no elements, for an item of a loop. An item
  #     is small, and there can be many.
  #   * `make.(:id, values)` gives the `id` of the first element, or `nil`.
  #
  # The parts of a template are texts and these values:
  #
  #   * `{:place, name, parts}` - a part that can change alone. Its name is different from
  #     the other names in the same template.
  #   * `{:list, name, items}` - the items of a loop. An item is
  #     `{:item, name, id, template, hash}`: it has no parts, because a page can have many
  #     items, and most of them do not change. `item/1` gives its place.
  #   * `{:items, name, templates}` - a list before its items have names.
  #   * `{:element, name, parts}` - a place for an element with a value in its tag. Its name
  #     is not in the names of the places in it: in a template, each place has its number.
  #   * `{:initial, value}` - a part that does not change the page.
  #   * `{:page, []}` - the place of the page in its document.
  #   * `{:id, parts}` - the `id` of the first element. It has no HTML.

  @behaviour EEx.Engine

  import ARIA.Template, only: [to_iodata: 1]

  alias ARIA.Accessibility
  alias ARIA.Template.HEEx
  alias ARIA.Template.Values

  @heex Phoenix.LiveView.Rendered

  @doc """
  The parts of a template. `old` is the parts from before a change: an item with the same
  values is then the same term, and needs no work.
  """
  def parts(template, old \\ nil), do: template |> read() |> put_items(old)

  defp read({:safe, [{:template, make, values}]}), do: make.(:parts, values)
  defp read({:safe, parts}), do: parts
  defp read(%{__struct__: @heex} = heex), do: heex |> HEEx.template() |> read()
  defp read(list) when is_list(list), do: Enum.map(list, &read/1)
  defp read(number) when is_integer(number), do: Integer.to_string(number)

  defp read(value) do
    String.replace(to_string(value), ["&", "<", ">", "\"", "'"], fn <<char>> -> "&##{char};" end)
  end

  # A value in text.
  def place(name, list) when is_list(list) do
    if list == [] or Enum.any?(list, &template?/1),
      do: {:items, name, list},
      else: {:place, name, read(list)}
  end

  def place(name, value), do: one_place(name, read(value))

  defp one_place(_name, [{:initial, _value} = part]), do: part
  defp one_place(name, [{:place, _name, parts}]), do: {:place, name, parts}
  defp one_place(name, parts), do: {:place, name, parts}

  defp template?({:safe, _parts}), do: true
  defp template?(%{__struct__: @heex}), do: true
  defp template?(value), do: is_list(value)

  # Gives the names to the items of each list. The same template has its lists at the same
  # positions as before.
  defp put_items([part | parts], [old | olds]),
    do: [put_items(part, old) | put_items(parts, olds)]

  defp put_items([part | parts], old), do: [put_items(part, old) | put_items(parts, old)]

  defp put_items({:items, name, templates}, {:list, _name, old}),
    do: {:list, name, items(templates, old)}

  defp put_items({:items, name, templates}, _old), do: {:list, name, items(templates, [])}

  defp put_items({kind, name, parts}, {kind, _name, old}) when kind in [:place, :element],
    do: {kind, name, put_items(parts, old)}

  defp put_items({kind, name, parts}, _old) when kind in [:place, :element],
    do: {kind, name, put_items(parts, nil)}

  defp put_items(part, _old), do: part

  # The name of an item is the `id` of its first element. When an item has none, or two
  # items have the same one, the name of each item is its number.
  defp items(templates, old) do
    {items, same_ids?} = items(templates, old, [], true)
    if same_ids?, do: items, else: put_names(items)
  end

  # Each item, and if the list has the same ids as before.
  defp items([], old, items, same_ids?), do: {Enum.reverse(items), same_ids? and old == []}

  defp items([%{__struct__: @heex} = heex | templates], old, items, same_ids?),
    do: items([HEEx.template(heex) | templates], old, items, same_ids?)

  defp items([template | templates], [{:item, _, _, template, _} = item | old], items, same_ids?),
    do: items(templates, old, [item | items], same_ids?)

  # The list does not have the item before this one now.
  defp items(
         [template | _] = templates,
         [_removed, {:item, _, _, template, _} = item | old],
         items,
         _
       ),
       do: items(templates, [item | old], items, false)

  defp items([template | templates], old, items, same_ids?) do
    id = id(template)
    item = {:item, id, id, template, :erlang.phash2(template, 4_294_967_296)}

    case old do
      [{:item, name, ^id, _template, _hash} | old] ->
        items(templates, old, [put_elem(item, 1, name) | items], same_ids?)

      _new ->
        items(templates, old, [item | items], false)
    end
  end

  defp put_names(items) do
    ids = for {:item, _name, id, _template, _hash} <- items, do: id

    names =
      if nil in ids or map_size(:maps.from_keys(ids, nil)) < length(ids),
        do: Enum.map(1..length(ids)//1, &Integer.to_string/1),
        else: ids

    Enum.zip_with(names, items, &put_elem(&2, 1, &1))
  end

  @doc "The place of an item."
  def item({:item, name, _id, template, _hash}),
    do: {:place, name, template |> item_parts() |> put_items(nil)}

  defp item_parts(template) do
    parts =
      case template do
        {:safe, [{:template, make, values}]} -> make.(:item, values)
        list when is_list(list) -> [place("1", list)]
        value -> read(value)
      end

    case parts do
      [{:place, _name, parts}] -> parts
      parts -> parts
    end
  end

  defp id({:safe, [{:template, make, values}]} = template),
    do: id_text(make.(:id, values)) || parts_id(item_parts(template))

  defp id(template), do: parts_id(item_parts(template))

  defp parts_id([{:id, parts} | _parts]), do: id_text(parts)
  defp parts_id([{:place, _name, parts} | _parts]), do: parts_id(parts)

  defp parts_id([text | parts]) when is_binary(text),
    do: if(String.trim(text) == "", do: parts_id(parts))

  defp parts_id(_parts), do: nil

  # Only letters, digits, `-`, and `_` stay: a name is in a marker, and a dot is between two
  # names.
  defp id_text(nil), do: nil

  defp id_text(parts) do
    case IO.iodata_to_binary(to_iodata(parts)) do
      "" -> nil
      id -> URI.encode(id, &(&1 in ?a..?z or &1 in ?A..?Z or &1 in ?0..?9 or &1 in ~c"-_"))
    end
  end

  # A value with no places in it.
  def flat(value), do: value |> read() |> join()

  defp join({:items, _name, templates}), do: Enum.map(templates, &flat/1)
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

  # An attribute with the values "true" and "false", such as `aria-expanded`.
  def true_false(name, {:safe, [{:initial, value}]}),
    do: {:initial, {:safe, true_false(name, value)}}

  def true_false(name, value) when is_boolean(value), do: attribute(name, to_string(value))
  def true_false(name, value), do: attribute(name, value)

  def attribute_value([_name, _quote, value, _end]), do: value
  def attribute_value(_attribute), do: ""

  # The state of the engine has the code of the user, the values, and the parts, each from the
  # last to the first, and the number of the places.
  @impl EEx.Engine
  def init(options),
    do: %{code: [], values: [], parts: [], places: 0, where: {:text, 0}, file: options[:file]}

  @impl EEx.Engine
  def handle_begin(state), do: %{state | code: [], values: [], parts: [], places: 0}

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

  defp add(part, state) when is_binary(part) or elem(part, 0) in [:open, :close, :lines],
    do: Values.add(part, state)

  defp add({:place, expr}, state) do
    places = state.places + 1
    add({:place, Integer.to_string(places), expr}, %{state | places: places})
  end

  defp add(value, state) do
    number = length(state.values) + 1
    variable = Macro.var(:"part#{number}", __MODULE__)
    given = Macro.var(:"value#{number}", __MODULE__)

    {part, make, expr, state} =
      case value do
        {:place, name, expr} ->
          {variable, call(:place, [name, given]), expr, state}

        {:attribute, name, expr} ->
          kind =
            if name |> String.trim() |> Accessibility.true_false?(),
              do: :true_false,
              else: :attribute

          {{:attribute, name, variable}, call(kind, [name, given]), expr, Values.mark(state)}

        {kind, expr} ->
          {{:value, variable}, call(kind, [given]), expr, Values.mark(state)}
      end

    code = quote do: unquote(given) = unquote(expr)
    value = {variable, given, make}
    Values.add(part, %{state | code: [code | state.code], values: [value | state.values]})
  end

  defp call(name, arguments),
    do: quote(do: unquote(__MODULE__).unquote(name)(unquote_splicing(arguments)))

  @impl EEx.Engine
  def handle_end(state), do: handle_body(state)

  @impl EEx.Engine
  def handle_body(state) do
    parts = Values.parts(state)
    flat = Values.flat(parts)
    values = Enum.reverse(state.values)
    id = first_id(flat)

    clauses =
      if(flat == parts, do: [], else: [clause(:item, values, body(id, flat))]) ++
        [clause(:id, values, id), clause(quote(do: _parts), values, body(id, parts))]

    quote do
      unquote_splicing(Enum.reverse(state.code))

      {:safe,
       [
         {:template, unquote({:fn, [], clauses}),
          unquote(for {_part, given, _make} <- values, do: given)}
       ]}
    end
  end

  defp body(nil, parts), do: Enum.map(parts, &part/1)
  defp body(id, parts), do: [{:id, id} | body(nil, parts)]

  # One clause of the function that makes the parts. It makes only the parts that it has.
  defp clause(kind, values, body) do
    {_body, used} = Macro.prewalk(body, MapSet.new(), &{&1, used(&1, &2)})
    values = for {{part, _, _}, given, _make} = value <- values, do: {part in used, given, value}
    given = for {used?, given, _value} <- values, do: if(used?, do: given, else: quote(do: _))

    code =
      for {true, _given, {part, _, make}} <- values, do: quote(do: unquote(part) = unquote(make))

    {:->, [],
     [
       [kind, given],
       quote(
         do:
           (
             unquote_splicing(code)
             unquote(body)
           )
       )
     ]}
  end

  defp used({name, _meta, __MODULE__}, used), do: MapSet.put(used, name)
  defp used(_code, used), do: used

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

    if id = find_id(text), do: id |> String.split("\0") |> id_parts(parts)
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
