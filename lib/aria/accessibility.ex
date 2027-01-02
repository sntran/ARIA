defmodule ARIA.Accessibility do
  @moduledoc false
  # The role and the name of each element, as a browser gives them to a screen reader, and the
  # faults that the HTML shows:
  #
  #   * the role: HTML Accessibility API Mappings, https://www.w3.org/TR/html-aam-1.0/
  #   * the name: Accessible Name and Description Computation, https://www.w3.org/TR/accname-1.2/
  #   * the attributes: WAI-ARIA, https://www.w3.org/TR/wai-aria-1.3/
  #
  # The functions have only the HTML: they do not know the CSS. In the text of a template, `\0`
  # is a value that nobody knows.

  import ARIA.HTML, only: [get: 2]

  alias ARIA.HTML

  @unknown "\0"

  @roles ~w(alert alertdialog application article banner blockquote button caption cell checkbox
            code columnheader combobox comment complementary contentinfo definition deletion dialog
            directory document emphasis feed figure form generic grid gridcell group heading image
            img insertion link list listbox listitem log main mark marquee math menu menubar
            menuitem menuitemcheckbox menuitemradio meter navigation none note option paragraph
            presentation progressbar radio radiogroup region row rowgroup rowheader scrollbar
            search searchbox sectionfooter sectionheader separator slider spinbutton status strong
            subscript suggestion superscript switch tab table tablist tabpanel term textbox time
            timer toolbar tooltip tree treegrid treeitem)

  # A role of a different module of WAI-ARIA.
  @modules ~r/^(doc|graphics)-/

  # The elements that have one role.
  @elements %{
    "address" => "group",
    "article" => "article",
    "blockquote" => "blockquote",
    "button" => "button",
    "caption" => "caption",
    "code" => "code",
    "datalist" => "listbox",
    "del" => "deletion",
    "details" => "group",
    "dfn" => "term",
    "dialog" => "dialog",
    "em" => "emphasis",
    "fieldset" => "group",
    "figure" => "figure",
    "h1" => "heading",
    "h2" => "heading",
    "h3" => "heading",
    "h4" => "heading",
    "h5" => "heading",
    "h6" => "heading",
    "hgroup" => "group",
    "hr" => "separator",
    "ins" => "insertion",
    "li" => "listitem",
    "main" => "main",
    "mark" => "mark",
    "math" => "math",
    "menu" => "list",
    "meter" => "meter",
    "nav" => "navigation",
    "ol" => "list",
    "optgroup" => "group",
    "option" => "option",
    "output" => "status",
    "p" => "paragraph",
    "progress" => "progressbar",
    "search" => "search",
    "strong" => "strong",
    "sub" => "subscript",
    "sup" => "superscript",
    "table" => "table",
    "tbody" => "rowgroup",
    "td" => "cell",
    "textarea" => "textbox",
    "tfoot" => "rowgroup",
    "thead" => "rowgroup",
    "time" => "time",
    "tr" => "row",
    "ul" => "list"
  }

  @inputs %{
    "button" => "button",
    "checkbox" => "checkbox",
    "image" => "button",
    "number" => "spinbutton",
    "radio" => "radio",
    "range" => "slider",
    "reset" => "button",
    "search" => "searchbox",
    "submit" => "button"
  }

  # A field with no role in HTML-AAM. Its name has the same rules.
  @no_role ~w(color date datetime-local file month password time week)

  # The text in these elements is the name of the element.
  @name_from_content ~w(button cell checkbox columnheader gridcell heading link menuitem
                        menuitemcheckbox menuitemradio option radio row rowheader switch tab
                        tooltip treeitem)

  # WAI-ARIA tells that these roles need a name. A name from the HTML is not necessary for the
  # others that need one: a table, a heading, or a cell shows its text.
  @needs_name ~w(alertdialog button checkbox combobox dialog img image link listbox menuitem
                 menuitemcheckbox menuitemradio meter progressbar radio radiogroup searchbox slider
                 spinbutton switch textbox tree)

  @sections ~w(article aside nav section)

  # No `<label>` of a different template can be around an element that is in one of these.
  @blocks ~w(address article aside blockquote body details dialog div dl dd dt fieldset figcaption
             figure footer form h1 h2 h3 h4 h5 h6 header hgroup li main menu nav ol p section search
             table tbody td tfoot th thead tr ul)

  # There is no space between the text of these elements and the text around them.
  @inline ~w(a abbr b bdi bdo cite code data del dfn em font i ins kbd label mark output q s samp
             slot small span strong sub sup time u var)

  # The values of an attribute: `true` is for all the values, `:ids` for the `id` of elements.
  @true_false ~w(true false)
  @attributes %{
    "aria-activedescendant" => :ids,
    "aria-atomic" => @true_false,
    "aria-autocomplete" => ~w(inline list both none),
    "aria-braillelabel" => true,
    "aria-brailleroledescription" => true,
    "aria-busy" => @true_false,
    "aria-checked" => ~w(true false mixed undefined),
    "aria-colcount" => true,
    "aria-colindex" => true,
    "aria-colindextext" => true,
    "aria-colspan" => true,
    "aria-controls" => :ids,
    "aria-current" => ~w(true false page step location date time),
    "aria-describedby" => :ids,
    "aria-description" => true,
    "aria-details" => :ids,
    "aria-disabled" => @true_false,
    "aria-dropeffect" => true,
    "aria-errormessage" => :ids,
    "aria-expanded" => ~w(true false undefined),
    "aria-flowto" => :ids,
    "aria-grabbed" => ~w(true false undefined),
    "aria-haspopup" => ~w(true false menu listbox tree grid dialog),
    "aria-hidden" => ~w(true false undefined),
    "aria-invalid" => ~w(true false grammar spelling),
    "aria-keyshortcuts" => true,
    "aria-label" => true,
    "aria-labelledby" => :ids,
    "aria-level" => true,
    "aria-live" => ~w(assertive off polite),
    "aria-modal" => @true_false,
    "aria-multiline" => @true_false,
    "aria-multiselectable" => @true_false,
    "aria-orientation" => ~w(horizontal vertical undefined),
    "aria-owns" => :ids,
    "aria-placeholder" => true,
    "aria-posinset" => true,
    "aria-pressed" => ~w(true false mixed undefined),
    "aria-readonly" => @true_false,
    "aria-relevant" => true,
    "aria-required" => @true_false,
    "aria-roledescription" => true,
    "aria-rowcount" => true,
    "aria-rowindex" => true,
    "aria-rowindextext" => true,
    "aria-rowspan" => true,
    "aria-selected" => ~w(true false undefined),
    "aria-setsize" => true,
    "aria-sort" => ~w(ascending descending none other),
    "aria-valuemax" => true,
    "aria-valuemin" => true,
    "aria-valuenow" => true,
    "aria-valuetext" => true
  }

  @doc "If `true` and `false` are values of an attribute, and not its presence."
  def true_false?("aria-" <> _ = name),
    do: is_list(@attributes[name]) and "false" in @attributes[name]

  def true_false?(name), do: name in ~w(contenteditable draggable spellcheck writingsuggestions)

  @doc """
  Reads the nodes of a page. The result has each element with the elements around it, from
  the nearest one, and the elements by their `id`.
  """
  def read(nodes) do
    elements = nodes |> walk([]) |> List.flatten()

    ids =
      for {element, _around} <- Enum.reverse(elements),
          id = get(element, "id"),
          into: %{},
          do: {id, element}

    labels = for {%{tag: "label"} = label, _around} <- elements, do: label
    %{elements: elements, ids: ids, labels: labels}
  end

  defp walk(nodes, around) do
    for %HTML{} = element <- nodes,
        do: [{element, around} | walk(element.children, [element | around])]
  end

  @doc "The role of an element in the elements `around` it, or `nil`."
  def role(page, {element, around}) do
    case known_role(element) do
      role when role in ["none", "presentation"] -> nil
      "image" -> "img"
      nil -> html_role(element, page, around)
      role -> role
    end
  end

  defp known_role(element),
    do: element |> get("role") |> words() |> Enum.find(&(&1 in @roles or &1 =~ @modules))

  defp html_role(%{tag: tag} = element, _page, _around) when tag in ["a", "area"],
    do: if(get(element, "href"), do: "link")

  defp html_role(%{tag: "img"} = element, _page, _around),
    do: if(get(element, "alt") != "" or named?(element), do: "img")

  defp html_role(%{tag: "svg"}, _page, _around), do: nil

  defp html_role(%{tag: "input"} = element, _page, _around) do
    type = input_type(element)

    cond do
      type in ["text", "search"] and get(element, "list") -> "combobox"
      type == "text" -> "textbox"
      true -> @inputs[type]
    end
  end

  defp html_role(%{tag: "select"} = element, _page, _around) do
    size = element |> get("size") |> to_string() |> Integer.parse()

    if get(element, "multiple") || match?({size, _} when size > 1, size),
      do: "listbox",
      else: "combobox"
  end

  defp html_role(%{tag: "summary"}, _page, [%{tag: "details"} | _]), do: "button"

  defp html_role(%{tag: "th"} = element, _page, _around),
    do: if(get(element, "scope") in ["row", "rowgroup"], do: "rowheader", else: "columnheader")

  defp html_role(%{tag: tag}, _page, around) when tag in ["header", "footer"] do
    if not Enum.any?(around, &(&1.tag in ["main" | @sections])),
      do: if(tag == "header", do: "banner", else: "contentinfo")
  end

  defp html_role(%{tag: "aside"} = element, page, around) do
    if not Enum.any?(around, &(&1.tag in @sections)) or name(page, {element, around}) != "",
      do: "complementary"
  end

  defp html_role(%{tag: tag} = element, page, around) when tag in ["section", "form"] do
    if name(page, {element, around}) != "",
      do: if(tag == "section", do: "region", else: "form")
  end

  defp html_role(%{tag: tag}, _page, _around), do: @elements[tag]

  @doc "The type of an `<input>`."
  def input_type(element) do
    type = String.downcase(get(element, "type") || "text")
    # The browser shows a field for text for the other types.
    if type in @no_role or type == "hidden" or is_map_key(@inputs, type), do: type, else: "text"
  end

  @doc "If the user can change the value of an element."
  def field?(%{tag: "input"} = element),
    do: input_type(element) not in ["hidden", "submit", "reset", "button", "image"]

  def field?(%{tag: tag}), do: tag in ["select", "textarea"]

  defp named?(element),
    do: Enum.any?(["aria-label", "aria-labelledby", "title"], &(text(get(element, &1)) != ""))

  @doc "If a screen reader does not read the element."
  def hidden?({element, around}),
    do: Enum.any?([element | around], &hides?/1) or closed?(element, around)

  defp hides?(%{tag: tag} = element) do
    tag in ["head", "template", "datalist"] or get(element, "aria-hidden") == "true" or
      Enum.any?(["hidden", "inert"], &(get(element, &1) not in [nil, @unknown])) or
      (tag == "dialog" and get(element, "open") == nil) or
      (get(element, "popover") != nil and not element.open) or
      (tag == "input" and input_type(element) == "hidden")
  end

  # In a closed `<details>`, only the first `<summary>` is there.
  defp closed?(element, [%{tag: "details"} = details | around]) do
    first = Enum.find(details.children, &match?(%{tag: "summary"}, &1))
    (get(details, "open") == nil and element != first) or closed?(details, around)
  end

  defp closed?(_element, [parent | around]), do: closed?(parent, around)
  defp closed?(_element, []), do: false

  @doc "The name of an element, or an empty text. With `\\0`, it has a value of a template."
  def name(page, {element, around}) do
    first([
      fn -> labelled(page, element) end,
      fn -> text(get(element, "aria-label")) end,
      fn -> html_name(page, element, around) end,
      fn -> text(get(element, "title")) end,
      fn -> if field?(element), do: text(get(element, "placeholder")), else: "" end
    ])
  end

  defp first(sources), do: Enum.find_value(sources, "", &with("" <- &1.(), do: nil))

  defp labelled(page, element), do: id_texts(page, element, "aria-labelledby")

  # The texts of different elements.
  defp id_texts(page, element, attribute) do
    element |> get(attribute) |> words() |> Enum.map_join(" ", &id_text(page, &1)) |> text()
  end

  defp id_text(%{ids: ids}, id) when is_map_key(ids, id) do
    label = ids[id]
    first([fn -> text(get(label, "aria-label")) end, fn -> content(label) end])
  end

  # An element that is not in the template is not known.
  defp id_text(page, id), do: if(page[:template] || id == @unknown, do: @unknown, else: "")

  @named_by_child %{
    "fieldset" => "legend",
    "figure" => "figcaption",
    "svg" => "title",
    "table" => "caption"
  }

  defp html_name(_page, %{tag: tag} = element, _around) when tag in ["img", "area"],
    do: text(get(element, "alt"))

  defp html_name(page, %{tag: "input"} = element, around), do: input_name(page, element, around)

  defp html_name(page, %{tag: tag} = element, around)
       when tag in ["select", "textarea", "meter", "output", "progress"],
       do: label(page, element, around)

  defp html_name(_page, %{tag: tag} = element, _around) when is_map_key(@named_by_child, tag),
    do: child_name(element, @named_by_child[tag])

  defp html_name(page, %{tag: "button"} = element, around),
    do: first([fn -> label(page, element, around) end, fn -> content(element) end])

  defp html_name(_page, %{tag: tag} = element, _around) when tag in ["optgroup", "option"],
    do: first([fn -> text(get(element, "label")) end, fn -> content(element) end])

  defp html_name(_page, element, _around) do
    role = known_role(element)

    if (role && role in @name_from_content) || (role == nil and named_by_content?(element)),
      do: content(element),
      else: ""
  end

  defp named_by_content?(%{tag: tag}) when tag in ["summary", "th"], do: true
  defp named_by_content?(%{tag: "a"} = element), do: get(element, "href") != nil
  defp named_by_content?(%{tag: tag}), do: @elements[tag] in @name_from_content

  defp input_name(page, element, around) do
    label = fn -> label(page, element, around) end
    value = fn -> text(get(element, "value")) end

    case input_type(element) do
      "submit" ->
        first([label, value, fn -> "Submit" end])

      "reset" ->
        first([label, value, fn -> "Reset" end])

      "button" ->
        first([label, value])

      "image" ->
        first([
          label,
          fn -> text(get(element, "alt")) end,
          fn -> text(get(element, "title")) end,
          fn -> "Submit" end
        ])

      _field ->
        label.()
    end
  end

  # The labels of a field: each `<label for>` with its `id`, and the `<label>` around it.
  defp label(page, element, around) do
    id = get(element, "id")
    near = Enum.find(around, &(&1.tag == "label"))
    near = if near && get(near, "for") in [nil, id], do: near

    page.labels
    |> Enum.filter(&(&1 == near or (id != nil and get(&1, "for") == id)))
    |> Enum.map_join(" ", &content(&1, element))
    |> text()
  end

  defp child_name(element, tag) do
    case Enum.find(element.children, &match?(%{tag: ^tag}, &1)) do
      nil -> ""
      child -> content(child)
    end
  end

  @doc "The text of an element, with the names of the pictures and the values of the fields in it."
  def content(element, field \\ nil), do: element.children |> contents(field) |> text()

  defp contents(nodes, field), do: Enum.map(nodes, &node_text(&1, field))

  defp node_text(text, _field) when is_binary(text), do: text
  # The field is not a part of its own name.
  defp node_text(field, field), do: " "

  defp node_text(element, field) do
    label = text(get(element, "aria-label"))

    cond do
      hides?(element) -> ""
      label != "" -> [" ", label, " "]
      field?(element) -> [" ", value(element), " "]
      true -> element_text(element, field)
    end
  end

  defp element_text(%{tag: "img"} = element, _field), do: [" ", text(get(element, "alt")), " "]
  defp element_text(%{tag: "br"}, _field), do: " "
  defp element_text(%{tag: "svg"} = element, _field), do: [" ", child_name(element, "title"), " "]

  # The nodes of the slot are in a different template.
  defp element_text(%{tag: "slot", attributes: attributes} = element, field) do
    filled? = List.keymember?(attributes, "filled", 0)
    [if(filled?, do: "", else: @unknown) | contents(element.children, field)]
  end

  defp element_text(%{tag: tag} = element, field) when tag in @inline,
    do: contents(element.children, field)

  defp element_text(element, field), do: [" ", contents(element.children, field), " "]

  @doc "The text in a field, as the user sees it."
  def value(%{tag: "textarea"} = element), do: Enum.join(element.children)

  def value(%{tag: "select"} = element),
    do: element |> selected() |> Enum.map_join(" ", &content/1)

  def value(element) do
    if input_type(element) in ["checkbox", "radio"],
      do: "",
      else: get(element, "value") || ""
  end

  @doc "The text that tells more about an element than its name: a help, or an error."
  def description(page, element) do
    first([
      fn -> id_texts(page, element, "aria-describedby") end,
      fn -> text(get(element, "aria-description")) end
    ])
  end

  @doc "The selected options of a `<select>`."
  def selected(select) do
    options =
      for {%{tag: "option"} = option, _around} <- read(select.children).elements, do: option

    case {Enum.filter(options, &get(&1, "selected")), get(select, "multiple")} do
      {[], nil} -> Enum.take(options, 1)
      {selected, nil} -> Enum.take(selected, -1)
      {selected, _multiple} -> selected
    end
  end

  defp text(nil), do: ""
  defp text(text), do: text |> IO.iodata_to_binary() |> words() |> Enum.join(" ")
  defp words(nil), do: []
  defp words(text), do: String.split(text, ~r/[ \t\r\n\f]+/, trim: true)

  @doc """
  The faults of the nodes, as `{line, text}`. With `template: true`, the nodes are only a part
  of a page: an element in a different part can correct a fault, and the result has only the
  faults that are certain.
  """
  def faults(nodes, options \\ []) do
    page = nodes |> read() |> Map.put(:template, options[:template] == true)

    for element <- page.elements,
        text <- element_faults(page, element),
        do: {elem(element, 0).line, text}
  end

  defp element_faults(page, {element, _around} = place) do
    faults = attribute_faults(page, element) ++ role_faults(element)
    # In `<div <%= attributes %>>`, nobody knows the names of the attributes.
    known? = Enum.all?(element.attributes, fn {name, _value} -> name != @unknown end)

    if known? and (page.template || not hidden?(place)),
      do: faults ++ name_faults(page, place),
      else: faults
  end

  defp role_faults(element) do
    roles = element |> get("role") |> words()

    if (roles == [] or known_role(element)) || @unknown in roles,
      do: [],
      else: [~s(There is no role "#{hd(roles)}" in WAI-ARIA.#{near(hd(roles), @roles)})]
  end

  defp attribute_faults(page, element) do
    Enum.flat_map(element.attributes, fn
      {"aria-" <> _ = name, value} ->
        List.wrap(value_fault(page, name, String.trim(value), @attributes[name]))

      {name, id} when name in ["for", "commandfor", "popovertarget"] ->
        List.wrap(value_fault(page, name, id, :ids))

      _other ->
        []
    end)
  end

  defp value_fault(_page, name, _value, nil),
    do: "There is no attribute #{name} in WAI-ARIA.#{near(name, Map.keys(@attributes))}"

  defp value_fault(_page, _name, _value, true), do: nil

  defp value_fault(%{template: true}, _name, _ids, :ids), do: nil

  defp value_fault(page, name, ids, :ids) do
    case Enum.reject(words(ids), &is_map_key(page.ids, &1)) do
      [] -> nil
      [id | _] -> ~s(#{name}="#{ids}": there is no element with the id "#{id}".)
    end
  end

  defp value_fault(_page, name, value, values) do
    if value not in values and not String.contains?(value, @unknown),
      do: ~s(#{name}="#{value}" is not correct. Its values are #{Enum.join(values, ", ")}.)
  end

  defp near(text, names) do
    distance =
      &String.jaro_distance(String.trim_leading(&1, "aria-"), String.trim_leading(text, "aria-"))

    name = Enum.max_by(names, distance)
    if distance.(name) > 0.85, do: " Did you mean #{name}?", else: ""
  end

  defp name_faults(_page, {%{tag: "html"} = element, _around}) do
    if text(get(element, "lang")) == "",
      do: [~s(<html> needs the language of the page: <html lang="en">.)],
      else: []
  end

  defp name_faults(page, {element, _around} = place) do
    if name_fault?(page, place), do: [name_text(element)], else: []
  end

  defp name_fault?(page, {%{tag: "img"} = element, _around} = place) do
    get(element, "alt") == nil and name(page, place) == "" and
      get(element, "role") not in ["none", "presentation"] and
      get(element, "aria-hidden") != "true"
  end

  defp name_fault?(page, {%{tag: "iframe"}, _around} = place), do: name(page, place) == ""

  defp name_fault?(page, {element, around}) do
    field? = field?(element)
    # A placeholder goes away when the user types.
    given = %{element | attributes: List.keydelete(element.attributes, "placeholder", 0)}

    (field? or role(page, {element, around}) in @needs_name) and
      get(element, "aria-hidden") != "true" and name(page, {given, around}) == "" and
      (not page.template or not label_outside?(element, around, field?))
  end

  # A `<label>` can be in a different template.
  defp label_outside?(element, around, field?) do
    (field? or element.tag in ["meter", "progress"]) and
      (get(element, "id") != nil or not Enum.any?(around, &(&1.tag in @blocks)))
  end

  defp name_text(%{tag: "img"}),
    do:
      ~s(<img> needs a text in the attribute alt. For a picture with no information, write alt="".)

  defp name_text(%{tag: "iframe"}), do: "<iframe> needs a name in the attribute title."

  defp name_text(element) do
    if field?(element) do
      "#{tag(element)} needs a <label>. A placeholder is not a name: it goes away when the user types."
    else
      "#{tag(element)} needs a name for a screen reader: a text in it, or the attribute aria-label."
    end
  end

  # The tag in the text of a fault, with the attributes that help to find it.
  defp tag(element) do
    attributes =
      for {name, value} <- element.attributes,
          name in ["type", "name", "id", "href", "role", "value"],
          value != "",
          do: ~s( #{name}="#{String.replace(value, @unknown, "{{…}}")}")

    "<#{element.tag}#{attributes}>"
  end
end
