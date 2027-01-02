defmodule ARIA.HTML do
  @moduledoc false
  # Reads HTML as a tree, for the checks of a template and for the tests of a user. It is not
  # the full algorithm of the HTML Standard: it adds no element, and it moves none.
  #
  # A node is a text, or an element. In the text of a template, `\0` is a value. The element
  # with a shadow root has the nodes of the shadow root, and each `<slot>` has its nodes.

  # `at` is a number that no other element has: two elements can have the same content.
  # In the document of a test, `default` is the element from before the user changed it, `files`
  # are the files of the user, and `open` tells if a popover or a modal dialog is open.
  defstruct [:tag, :line, :at, :default, attributes: [], children: [], files: [], open: false]

  @type t :: %__MODULE__{
          tag: String.t(),
          line: pos_integer(),
          at: pos_integer(),
          attributes: [{String.t(), String.t()}],
          children: [tree_node()],
          default: t() | nil,
          files: [Web.File.t()],
          open: boolean()
        }

  @type tree_node() :: t() | String.t() | {:start, String.t()} | {:marker, String.t()} | :end

  @empty ~w(area base br col embed hr img input link meta source track wbr)
  @raw ~w(script style iframe noembed noframes xmp)
  @only_text ~w(title textarea)
  @foreign ~w(svg math)

  # An element of HTML can have no end tag. The start of these elements ends the nearest open
  # element of the first list, if no element of the second list is between the two.
  @ends Map.merge(
          %{
            "li" => {~w(li), ~w(ul ol menu)},
            "dt" => {~w(dt dd), ~w(dl)},
            "dd" => {~w(dt dd), ~w(dl)},
            "option" => {~w(option), ~w(select datalist optgroup)},
            "optgroup" => {~w(optgroup), ~w(select)},
            "tr" => {~w(tr), ~w(table)},
            "td" => {~w(td th), ~w(tr table)},
            "th" => {~w(td th), ~w(tr table)},
            "tbody" => {~w(thead tbody tfoot), ~w(table)},
            "tfoot" => {~w(thead tbody tfoot), ~w(table)}
          },
          Map.new(
            ~w(address article aside blockquote details div dl fieldset figcaption figure footer
               form h1 h2 h3 h4 h5 h6 header hgroup hr main menu nav ol p pre search section table
               ul),
            &{&1, {~w(p), ~w(button td th object)}}
          )
        )

  # The characters that a template has most often. The name of a different one stays.
  @characters %{
    "amp" => "&",
    "lt" => "<",
    "gt" => ">",
    "quot" => "\"",
    "apos" => "'",
    "nbsp" => "\u00A0",
    "lbrace" => "{",
    "rbrace" => "}",
    "hellip" => "…",
    "ndash" => "–",
    "mdash" => "—",
    "laquo" => "«",
    "raquo" => "»",
    "lsquo" => "‘",
    "rsquo" => "’",
    "ldquo" => "“",
    "rdquo" => "”",
    "times" => "×",
    "minus" => "−",
    "middot" => "·",
    "bull" => "•",
    "larr" => "←",
    "uarr" => "↑",
    "rarr" => "→",
    "darr" => "↓",
    "check" => "✓",
    "copy" => "©",
    "euro" => "€"
  }

  @doc """
  The nodes of an HTML text. `:line` is the number of its first line.

  With `at: number`, the result is the document of a browser: it has the markers of the places
  as `{:start, name}`, `{:marker, name}`, and `:end`, and the nodes of a shadow root are in
  their `<template>`. The `at` of each element is higher than the number.
  """
  @spec parse(String.t(), line: pos_integer(), at: non_neg_integer()) :: [tree_node()]
  def parse(html, options \\ []) do
    root = %__MODULE__{at: options[:at]}
    nodes = parse(html, options[:line] || 1, [{root, []}])
    if options[:at], do: nodes, else: flatten(nodes)
  end

  @doc "Gives an attribute to an element. `nil` removes it."
  def put(%__MODULE__{attributes: attributes} = element, name, nil),
    do: %{element | attributes: List.keydelete(attributes, name, 0)}

  def put(%__MODULE__{attributes: attributes} = element, name, value),
    do: %{element | attributes: List.keystore(attributes, name, 0, {name, value})}

  @doc "The value of an attribute, or `nil`."
  def get(%__MODULE__{attributes: attributes}, name) do
    with {_name, value} <- List.keyfind(attributes, name, 0), do: value
  end

  # The stack has the open elements, each with its nodes from the last to the first.
  defp parse("", _line, stack), do: end_all(stack)

  defp parse(html, line, stack) do
    case :binary.split(html, "<") do
      [text] -> end_all(add(stack, decode(text)))
      [text, rest] -> markup(rest, line + lines(text), add(stack, decode(text)))
    end
  end

  defp markup("!--" <> rest, line, stack), do: skip(rest, "-->", line, stack)

  defp markup("!" <> rest, line, stack), do: skip(rest, ">", line, stack)

  defp markup("?" <> rest, line, stack) do
    marker =
      case Regex.run(~r/^(start|end|marker)(?: name="([^"]*)")?>/, rest) do
        [_all, "end"] -> :end
        [_all, kind, name] -> {String.to_existing_atom(kind), name}
        nil -> ""
      end

    skip(rest, ">", line, if(at(stack), do: add(stack, marker), else: stack))
  end

  defp markup("/" <> rest, line, stack) do
    {tag, rest} = word(rest)
    skip(rest, ">", line, end_element(stack, tag))
  end

  defp markup(<<char, _rest::binary>> = html, line, stack)
       when char in ?a..?z or char in ?A..?Z do
    {tag, rest} = word(html)
    {attributes, closed?, rest, next} = attributes(rest, line, [])

    element = %__MODULE__{
      tag: tag,
      line: line,
      at: (at(stack) || 0) + byte_size(html),
      attributes: attributes
    }

    kind = kind(tag, closed?, foreign?(tag, stack))
    stack = end_before(stack, tag)

    case kind do
      :empty -> parse(rest, next, add(stack, element))
      :raw -> only_text(rest, next, add(stack, element), element)
      :only_text -> only_text(rest, next, stack, element)
      :nodes -> parse(rest, next, [{element, []} | stack])
    end
  end

  defp markup(rest, line, stack), do: parse(rest, line, add(stack, "<"))

  defp at(stack) do
    {root, _nodes} = List.last(stack)
    root.at
  end

  defp kind(_tag, true, true), do: :empty
  defp kind(tag, _closed?, _foreign?) when tag in @empty, do: :empty
  defp kind(tag, _closed?, false) when tag in @raw, do: :raw
  defp kind(tag, _closed?, false) when tag in @only_text, do: :only_text
  defp kind(_tag, _closed?, _foreign?), do: :nodes

  # In `<svg>`, `<path/>` has no end tag.
  defp foreign?(tag, _stack) when tag in @foreign, do: true
  defp foreign?(_tag, stack), do: Enum.any?(stack, fn {%{tag: tag}, _} -> tag in @foreign end)

  defp skip(html, mark, line, stack) do
    case :binary.split(html, mark) do
      [_text] -> end_all(stack)
      [text, rest] -> parse(rest, line + lines(text), stack)
    end
  end

  # The text of `<script>` and of the other raw elements is not for the user.
  defp only_text(html, line, stack, %{tag: tag} = element) do
    [text | rest] = Regex.split(~r{</#{tag}[^>]*>}i, html, parts: 2)
    line = line + lines(text)
    # A line that starts the text is not a part of it.
    text = text |> String.replace_prefix("\n", "") |> decode()
    stack = if tag in @raw, do: stack, else: add(stack, %{element | children: [text]})
    parse(Enum.join(rest), line, stack)
  end

  defp word(html) do
    [word] = Regex.run(~r/^[^\s\/>]*/, html)
    {String.downcase(word), drop(html, word)}
  end

  defp drop(html, start),
    do: binary_part(html, byte_size(start), byte_size(html) - byte_size(start))

  defp attributes(html, line, found) do
    [space] = Regex.run(~r/^[\s\/]*/, html)
    line = line + lines(space)

    case drop(html, space) do
      "" -> {Enum.reverse(found), false, "", line}
      ">" <> rest -> {Enum.reverse(found), String.ends_with?(space, "/"), rest, line}
      rest -> attribute(rest, line, found)
    end
  end

  @attribute ~r/^(=?[^\s\/>=]*)(?:(\s*=\s*)(?|"([^"]*)"?|'([^']*)'?|([^\s>]*)))?/

  defp attribute(html, line, found) do
    [all, name | value] = Regex.run(@attribute, html)
    name = String.downcase(name)
    value = value |> Enum.at(1, "") |> decode()
    # The first attribute with a name is the one of the element.
    found = if List.keymember?(found, name, 0), do: found, else: [{name, value} | found]
    attributes(drop(html, all), line + lines(all), found)
  end

  defp add(stack, ""), do: stack
  defp add([{element, nodes} | stack], node), do: [{element, [node | nodes]} | stack]

  defp end_before(stack, tag) do
    {tags, around} = Map.get(@ends, tag, {[], []})
    near = Enum.find_index(stack, fn {%{tag: tag}, _} -> tag in tags or tag in around end)

    case near && Enum.at(stack, near) do
      {%{tag: open}, _nodes} -> if open in tags, do: end_first(stack, near + 1), else: stack
      nil -> stack
    end
  end

  # An end tag with no start tag does nothing.
  defp end_element(stack, tag) do
    case Enum.find_index(stack, fn {element, _nodes} -> element.tag == tag end) do
      nil -> stack
      index -> end_first(stack, index + 1)
    end
  end

  defp end_first(stack, 0), do: stack

  defp end_first([{element, nodes} | stack], count),
    do: stack |> add(%{element | children: Enum.reverse(nodes)}) |> end_first(count - 1)

  defp end_all(stack) do
    [{_root, nodes}] = end_first(stack, length(stack) - 1)
    Enum.reverse(nodes)
  end

  @doc "Puts the nodes of an element in the slots of its shadow root, and removes the markers."
  def flatten(nodes) do
    for node <- nodes, is_binary(node) or is_struct(node), do: flatten_node(node)
  end

  defp flatten_node(text) when is_binary(text), do: text

  defp flatten_node(%{children: nodes} = element) do
    {shadow, light} =
      Enum.split_with(nodes, &(is_struct(&1) and get(&1, "shadowrootmode") != nil))

    light = flatten(light)

    case shadow do
      [root | _] ->
        %{element | children: root.children |> flatten() |> Enum.map(&fill(&1, light))}

      [] ->
        %{element | children: light}
    end
  end

  defp fill(%{tag: "slot"} = slot, light) do
    name = get(slot, "name") || ""
    filled = %{slot | attributes: [{"filled", ""} | slot.attributes]}

    case Enum.filter(light, &(slot_name(&1) == name)) do
      # A value of the template can be the nodes of this slot.
      [] -> if "\0" in light, do: slot, else: filled
      nodes -> %{filled | children: nodes}
    end
  end

  defp fill(%__MODULE__{} = element, light),
    do: %{element | children: Enum.map(element.children, &fill(&1, light))}

  defp fill(text, _light), do: text

  defp slot_name(%__MODULE__{} = element), do: get(element, "slot") || ""
  defp slot_name(_text), do: ""

  defp lines(text), do: length(:binary.matches(text, "\n"))

  defp decode(text) do
    if :binary.match(text, "&") == :nomatch,
      do: text,
      else: Regex.replace(~r/&(?:#x([0-9a-f]+)|#([0-9]+)|([a-z]+));/i, text, &character/4)
  end

  defp character(_all, hex, "", ""), do: unicode(String.to_integer(hex, 16))
  defp character(_all, _hex, number, ""), do: unicode(String.to_integer(number))
  defp character(all, _hex, _number, name), do: Map.get(@characters, name, all)

  defp unicode(number) when number in 1..0xD7FF or number in 0xE000..0x10FFFF,
    do: <<number::utf8>>

  defp unicode(_number), do: "\uFFFD"
end
