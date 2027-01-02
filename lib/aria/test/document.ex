defmodule ARIA.Test.Document do
  @moduledoc false
  # The document of a page in a test, with the changes of the server and of the user.
  #
  # `nodes` are the nodes of the HTML, with the markers of the places. An element keeps the text
  # of the user as long as no change replaces it, as in a browser. `page` has the elements with
  # their parents: see `ARIA.Accessibility.read/1`. A place of this list is an element with its
  # parents.

  import ARIA.HTML, only: [get: 2, put: 3]

  alias ARIA.Accessibility
  alias ARIA.HTML
  alias Web.URLSearchParams

  defstruct nodes: [], page: nil, size: 0

  @buttons ["submit", "image", "reset", "button"]
  @texts ["date", "datetime-local", "email", "month", "number", "password", "search"] ++
           ["tel", "text", "time", "url", "week"]

  # The changes of the server

  @doc "The document of an HTML text. The late values are at its end."
  def new(html), do: change(%__MODULE__{}, html)

  @doc "Puts the content of each `<template for>` in its place."
  def change(document, html) do
    {nodes, templates} = html |> HTML.parse(at: document.size) |> take_templates()
    nodes = if document.nodes == [], do: nodes, else: document.nodes
    nodes = Enum.reduce(templates, nodes, &replace!/2)
    read(%{document | nodes: nodes, size: document.size + byte_size(html)})
  end

  defp read(document),
    do: %{document | page: document.nodes |> HTML.flatten() |> Accessibility.read()}

  defp take_templates(nodes) do
    Enum.flat_map_reduce(nodes, [], fn
      %HTML{} = element, found ->
        case element.tag == "template" and get(element, "for") do
          name when is_binary(name) ->
            {[], found ++ [{name, element.children}]}

          _no ->
            {nodes, more} = take_templates(element.children)
            {[%{element | children: nodes}], found ++ more}
        end

      node, found ->
        {[node], found}
    end)
  end

  defp replace!({name, new}, nodes) do
    with ^nodes <- replace(nodes, name, new) do
      throw(
        {:error,
         """
         The page has no place "#{name}" for a change of the server. Did the HTML around it lose a \
         marker, such as <?start name="#{name}">?
         """}
      )
    end
  end

  defp replace(nodes, name, new) do
    case Enum.split_while(nodes, &(&1 not in [{:start, name}, {:marker, name}])) do
      {before, [{:marker, _name} | rest]} -> before ++ new ++ rest
      {before, [{:start, _name} | rest]} -> before ++ new ++ rest(rest, 1)
      {nodes, []} -> Enum.map(nodes, &replace_in(&1, name, new))
    end
  end

  defp replace_in(%HTML{} = element, name, new),
    do: %{element | children: replace(element.children, name, new)}

  defp replace_in(node, _name, _new), do: node

  # The nodes after a place. It ends at its own end marker, or with the element around it.
  defp rest(nodes, 0), do: nodes
  defp rest([], _level), do: []
  defp rest([:end | nodes], level), do: rest(nodes, level - 1)
  defp rest([{:start, _name} | nodes], level), do: rest(nodes, level + 1)
  defp rest([_node | nodes], level), do: rest(nodes, level)

  # Changes one element.
  defp update(document, %{at: at}, change),
    do: read(%{document | nodes: update_nodes(document.nodes, at, change)})

  defp update_nodes(nodes, at, change) do
    Enum.map(nodes, fn
      %HTML{at: ^at} = element -> change.(element)
      %HTML{} = element -> %{element | children: update_nodes(element.children, at, change)}
      node -> node
    end)
  end

  defp fail(text), do: throw({:error, text})

  # The elements

  @doc "The elements that a person finds. An open modal dialog hides the rest of the page."
  def shown(%{elements: elements}) do
    shown = Enum.reject(elements, &Accessibility.hidden?/1)

    case for {%{tag: "dialog", open: true} = dialog, _around} <- shown, do: dialog.at do
      [] -> shown
      dialogs -> inside(shown, [List.last(dialogs)], true)
    end
  end

  @doc "The elements in one of the elements with these numbers, and these elements themselves."
  def inside(places, numbers, themselves? \\ false) do
    Enum.filter(places, fn {element, around} ->
      (themselves? and element.at in numbers) or Enum.any?(around, &(&1.at in numbers))
    end)
  end

  @doc "If the user cannot use the element."
  def disabled?({element, around}) do
    get(element, "disabled") != nil or
      Enum.any?(around, &(&1.tag == "fieldset" and get(&1, "disabled") != nil))
  end

  @doc "The form of a field or of a button, or `nil`."
  def form(page, {element, around}) do
    case get(element, "form") do
      nil -> Enum.find(around, &(&1.tag == "form"))
      id -> page.ids[id]
    end
  end

  @doc "The fields and the buttons of a form."
  def controls(page, %{at: at}) do
    for {%{tag: tag}, _around} = place <- page.elements,
        tag in ["button", "input", "select", "textarea"],
        match?(%{at: ^at}, form(page, place)),
        do: place
  end

  defp submits?(%{tag: "input"} = input), do: type(input) in ["submit", "image"]

  # With a command, only the type makes a button that sends its form.
  defp submits?(%{tag: "button"} = button) do
    case type(button) do
      nil -> get(button, "command") == nil and get(button, "commandfor") == nil
      type -> type == "submit"
    end
  end

  defp submits?(_element), do: false

  @doc "The type of a field or of a button. `nil` is for a `<button>` with no type."
  def type(%{tag: "input"} = input) do
    type = input |> get("type") |> to_string() |> String.downcase()
    if type in @texts, do: type, else: Accessibility.input_type(input)
  end

  def type(%{tag: "button"} = button) do
    type = button |> get("type") |> to_string() |> String.downcase()
    if type in @buttons, do: type
  end

  def type(%{tag: tag}), do: tag

  # The actions of the user

  @doc """
  What a click does:

    * `{:link, href}` - the browser opens the URL.
    * `{:submit, form, button}` - the browser sends the form.
    * `{:command, name, value}` - the script of the page sends this command.
    * `{:field, document}` - the value of the field is a new one.
    * `{:document, document}` - the page shows a different part.
  """
  def click(document, {element, _around} = place) do
    cond do
      element.tag in ["a", "area"] and get(element, "download") == nil ->
        {:link, get(element, "href")}

      element.tag in ["a", "area"] ->
        fail("The link is a download: the page stays as it is. Test its URL with Plug.Test.")

      element.tag == "summary" ->
        {:document, open_details(document, place)}

      type(element) == "checkbox" ->
        {:field, check(document, element, get(element, "checked") == nil)}

      type(element) == "radio" ->
        {:field, check_radio(document, place)}

      true ->
        press(document, element, form(document.page, place))
    end
  end

  # "The button element" in the HTML Standard, with its sequence.
  defp press(document, element, form) do
    cond do
      form != nil and submits?(element) ->
        {:submit, form, element}

      form != nil and type(element) == "reset" ->
        {:document, reset(document, form)}

      form != nil and element.tag == "button" and type(element) == nil ->
        fail(
          ~s(A click on this button does nothing. In a form, a button with a command needs type="button".)
        )

      true ->
        press_command(document, element, get(element, "command"), get(element, "popovertarget"))
    end
  end

  defp press_command(_document, _element, nil, nil),
    do: fail("A click on this element does nothing: it has no form and no command.")

  defp press_command(document, element, nil, popover),
    do: command(document, element, popover_action(element), target(document, popover))

  defp press_command(document, element, command, _popover),
    do: command(document, element, command, target(document, get(element, "commandfor")))

  defp popover_action(button), do: (get(button, "popovertargetaction") || "toggle") <> "-popover"

  defp target(%{page: %{ids: ids}}, id) when is_map_key(ids, id), do: ids[id]
  defp target(_document, nil), do: fail("A command needs the attribute commandfor.")
  defp target(_document, id), do: fail(~s(There is no element with the id "#{id}".))

  defp command(_document, button, "--" <> name, _target),
    do: {:command, name, get(button, "value") || ""}

  defp command(document, _button, command, target) do
    {attribute, open} =
      case command do
        "show-modal" ->
          {"", true}

        "close" ->
          {nil, false}

        "request-close" ->
          {nil, false}

        "show-popover" ->
          {:popover, true}

        "hide-popover" ->
          {:popover, false}

        "toggle-popover" ->
          {:popover, not target.open}

        _other ->
          fail(~s(HTML has no command "#{command}". The name of your own one starts with "--".))
      end

    {:document, update(document, target, &set_open(&1, attribute, open))}
  end

  defp set_open(element, :popover, open), do: %{element | open: open}
  defp set_open(element, attribute, open), do: %{put(element, "open", attribute) | open: open}

  @doc "Closes the dialog around a form."
  def close_dialog(document, form) do
    {_form, around} =
      Enum.find(document.page.elements, fn {element, _} -> element.at == form.at end)

    case Enum.find(around, &(&1.tag == "dialog")) do
      nil -> fail(~s(A form with method="dialog" must be in a <dialog>.))
      dialog -> update(document, dialog, &set_open(&1, nil, false))
    end
  end

  # Only one `<details>` with the same name is open.
  defp open_details(document, {_summary, [%{tag: "details"} = details | _]}) do
    open? = get(details, "open") == nil
    name = get(details, "name")

    group =
      for {%{tag: "details"} = other, _} <- document.page.elements,
          name,
          get(other, "name") == name,
          do: other

    document =
      Enum.reduce(group, document, fn other, document ->
        update(document, other, &put(&1, "open", nil))
      end)

    update(document, details, &put(&1, "open", if(open?, do: "")))
  end

  defp check(document, field, on?),
    do: change_field(document, field, &put(&1, "checked", if(on?, do: "")))

  defp check_radio(document, {field, _around} = place) do
    group = group(document.page, form(document.page, place), field)
    Enum.reduce(group, document, &check(&2, &1, &1.at == field.at))
  end

  @doc "The radio buttons with the same name."
  def group(page, form, field) do
    name = get(field, "name")

    for {element, _around} <- if(form, do: controls(page, form), else: page.elements),
        element.at == field.at or
          (type(element) == "radio" and name not in [nil, ""] and get(element, "name") == name),
        do: element
  end

  @doc "Gives a field the value that the user types or selects."
  def fill(document, field, value) do
    case type(field) do
      "checkbox" ->
        check(document, field, value)

      "select" ->
        select(document, field, value |> List.wrap() |> Enum.map(&to_string/1))

      "textarea" ->
        change_field(document, field, &%{&1 | children: [to_string(value)]})

      "file" ->
        change_field(document, field, &%{&1 | files: List.wrap(value)})

      _text ->
        change_field(document, field, &put(&1, "value", to_string(value)))
    end
  end

  # The element before the first change is for a reset of its form.
  defp change_field(document, field, change),
    do: update(document, field, &%{change.(&1) | default: &1.default || &1})

  defp select(document, field, texts) do
    options =
      for {%{tag: "option"} = option, _around} <- Accessibility.read(field.children).elements,
          do: {option, Accessibility.content(option) in texts}

    Enum.reduce(options, document, fn {option, selected?}, document ->
      change_field(document, option, &put(&1, "selected", if(selected?, do: "")))
    end)
  end

  @doc "Gives the fields of a form the values that they had before the user."
  def reset(document, form) do
    for {field, _around} <- controls(document.page, form), reduce: document do
      document -> update(document, field, &reset/1)
    end
  end

  # An option can have a new text from the server.
  defp reset(%{tag: "option", default: %HTML{attributes: attributes}} = option),
    do: %{option | attributes: attributes, default: nil}

  defp reset(%{tag: tag} = element) when tag in ["select", "optgroup"],
    do: %{element | children: Enum.map(element.children, &reset/1)}

  defp reset(%HTML{} = element), do: element.default || element
  defp reset(node), do: node

  @doc "What the key Enter in a field does: see `click/2`."
  def enter(document, {field, _around} = place) do
    page = document.page
    form = form(page, place)

    if field.tag == "textarea", do: fail("The key Enter makes a new line in this field.")
    if form == nil, do: fail("The field has no form.")
    controls = controls(page, form)
    button = Enum.find(controls, fn {element, _around} -> submits?(element) end)
    texts = Enum.count(controls, fn {element, _around} -> type(element) in @texts end)

    cond do
      button == nil and texts > 1 ->
        fail("With no button and more than one field, the key Enter does not send a form.")

      button == nil ->
        {:submit, form, nil}

      disabled?(button) ->
        fail("The button of the form is disabled, thus the key Enter does nothing.")

      true ->
        {:submit, form, elem(button, 0)}
    end
  end

  @doc "Gives the fields of a search the values of the URL, as the script does."
  def search(document, form, params) do
    for {field, _around} <- controls(document.page, form),
        name = get(field, "name"),
        reduce: document do
      document ->
        values = URLSearchParams.get_all(params, name)

        case type(field) do
          type when type in [nil, "select", "file", "hidden" | @buttons] ->
            document

          type when type in ["checkbox", "radio"] ->
            check(document, field, (get(field, "value") || "on") in values)

          _text ->
            fill(document, field, List.first(values, ""))
        end
    end
  end

  # The form

  @doc "An attribute of a form. The button can have a different one, such as `formaction`."
  def attribute(form, button, name),
    do: (button && get(button, "form" <> name)) || get(form, name)

  @doc """
  The names and the values that the browser sends: "Constructing the entry list" in the HTML
  Standard.
  """
  def entries(page, form, button) do
    for {element, _around} = place <- controls(page, form),
        not disabled?(place),
        name = get(element, "name"),
        name != "",
        value <- values(element, button),
        do: {name, value}
  end

  # The button of the click is the only one with a value.
  defp values(%{at: at} = button, %{at: at}), do: [get(button, "value") || ""]
  defp values(field, _button), do: values_of(type(field), field)

  defp values_of(type, _button) when type in [nil | @buttons], do: []

  defp values_of(type, field) when type in ["checkbox", "radio"],
    do: if(get(field, "checked"), do: [get(field, "value") || "on"], else: [])

  defp values_of("file", %{files: []}), do: [Web.File.new([], "")]
  defp values_of("file", field), do: field.files
  defp values_of(_text, field), do: texts(field)

  @doc "The values of a field with a text, or of a `<select>`."
  def texts(%{tag: "select"} = field) do
    for option <- Accessibility.selected(field),
        get(option, "disabled") == nil,
        do: get(option, "value") || Accessibility.content(option)
  end

  def texts(field), do: [Accessibility.value(field)]
end
