defmodule ARIA.Test do
  @moduledoc """
  Tests of a page, as a person uses it: with a screen reader, a keyboard, or a mouse.

      defmodule MyApp.CounterTest do
        use ExUnit.Case, async: true

        import ARIA.Test

        test "a click adds one" do
          page = open(MyApp.Router, "/counter/41")
          click(page, "button", "Add one")
          assert text(page, "status") == "42"
        end
      end

  A test finds an element by its role and its name, as a screen reader tells them. Thus a
  button with no name fails the test, and the test stays the same when the classes or the
  elements of the page change.

  The functions call the plug with no server and no browser. They send the same requests as
  the browser, and read the stream of its events.

  ## Roles and names

  HTML gives a role to most elements. These are the ones of the usual elements:

  | Role | Element | Its name |
  | --- | --- | --- |
  | `"button"` | `<button>`, `<input type="submit">`, `<summary>` | The text in it |
  | `"link"` | `<a href>` | The text in it |
  | `"textbox"` | `<input>`, `<textarea>` | Its `<label>` |
  | `"searchbox"`, `"spinbutton"`, `"slider"` | `<input>` with the type `search`, `number`, `range` | Its `<label>` |
  | `"checkbox"`, `"radio"` | `<input>` with this type | Its `<label>` |
  | `"combobox"` | `<select>` | Its `<label>` |
  | `"heading"`, `"row"`, `"cell"` | `<h1>` to `<h6>`, `<tr>`, `<td>` | The text in it |
  | `"table"`, `"group"` | `<table>`, `<fieldset>` | Its `<caption>`, its `<legend>` |
  | `"region"`, `"dialog"`, `"list"` | `<section>`, `<dialog>`, `<ul>` | `aria-labelledby` or `aria-label` |
  | `"status"` | `<output>` | Its `<label>` |

  The attributes `aria-labelledby` and `aria-label` give the name of each element. The name of
  an element in a test is a text, or a regular expression.

  ## Waiting

  After an action, the page of the test has all its changes: a test does not wait. Only a
  change from a different process comes later, for example a promise of the state or a message
  of a channel. `assert_has/4` and `refute_has/4` wait for it:

      click(page, "button", "Make the report")
      assert_has(page, "heading", "Report of 2026")

  ## The checks of each page

  After each action, the tool looks for the faults that `ARIA.Template` tells, now for the
  complete page: for example a field with no label, or `aria-describedby` with the `id` of an
  element that is not there. A fault fails the test. `open(plug, path, check: false)` does not
  look for them.

  ## With no script

  `open(plug, path, script: false)` is a browser that did not load the script: the forms and
  the links load the page again. The same test can run two times:

      for script <- [true, false] do
        test "a click adds one, with script: \#{script}" do
          page = open(MyApp.Router, "/counter/41", script: unquote(script))
          click(page, "button", "Add one")
          assert text(page, "status") == "42"
        end
      end

  ## The limits

  The tool has no CSS and does not run the scripts of the application. Use a true browser for
  these parts.
  """

  @compile {:no_warn_undefined, [ExUnit.AssertionError, ExUnit.Callbacks]}

  import ARIA.HTML, only: [get: 2]

  alias ARIA.Accessibility
  alias ARIA.Test.Document
  alias ARIA.Test.Element
  alias ARIA.Test.Tab
  alias ARIA.Test.Validity

  @enforce_keys [:tab]
  defstruct [:tab, within: []]

  @typedoc "An open page, or a part of it: see `within/3`."
  @opaque t :: %__MODULE__{tab: pid(), within: [{String.t(), name()}]}

  @typedoc "The name of an element. `nil` is for each name."
  @type name :: String.t() | Regex.t() | nil

  @doc """
  Opens a page, as a new tab of a browser does. `plug` is the router, or a plug with its
  options as `{plug, options}`.

  ## Options

    * `:conn` - the connection for the requests, with a session or with assigns:

          conn = Plug.Test.init_test_session(Plug.Test.conn(:get, "/"), user_id: user.id)
          page = open(MyApp.Router, "/", conn: conn)

    * `:script` - `false` for a browser with no script. The default is `true`.
    * `:check` - `false` to not look for the faults of each page. The default is `true`.
  """
  @spec open(module() | {module(), term()}, String.t(), keyword()) :: t()
  def open(plug, path, options \\ []) do
    options = Keyword.validate!(options, conn: %Plug.Conn{}, script: true, check: true)
    callers = [self() | Process.get(:"$callers", [])]
    plug = if is_atom(plug), do: {plug, []}, else: plug
    start = {Tab, [plug: plug, callers: callers] ++ options}
    page = %__MODULE__{tab: ExUnit.Callbacks.start_supervised!(start, id: make_ref())}
    run(page, {:open, path})
    page
  end

  @doc """
  The same page, but the other functions see only the elements in this one. The result of an
  action is still a change of all the page.

      assert page |> within("region", "Done") |> text("listitem") == "Buy tea"
  """
  @spec within(t(), String.t(), name()) :: t()
  def within(page, role, name \\ nil) do
    one(page, role, name, [])
    %{page | within: page.within ++ [{role, name}]}
  end

  @doc """
  Clicks on a control: a link, a button, a checkbox, a radio button, or the `<summary>` of a
  text that the user can open. The name must be the one of only one control in the page.

  The browser does not send a form with a field that is not correct, for example an empty one
  with the attribute `required`. This fails the test.
  """
  @spec click(t(), String.t(), name()) :: t()
  def click(page, role, name) do
    {element, _around} = place = one(page, role, name, [])
    if Document.disabled?(place), do: fail("The #{role} #{inspect(name)} is disabled.")
    run(page, {:click, element.at})
    page
  end

  @doc """
  Gives a field a value, as the user types it. `name` is the text of its `<label>`.

      fill(page, "Name", "Green tea")
      fill(page, "Number", 5)
      fill(page, "Day", ~D[2026-12-31])
      fill(page, "I agree", true)
      # The text of an option of a `<select>`. With `multiple`, it is a list.
      fill(page, "Kind", "Black")
      fill(page, "Picture", Web.File.new([bytes], "tea.png", type: "image/png"))

  In a form with the method GET, each change is a new search.
  """
  @spec fill(t(), name(), term()) :: t()
  def fill(page, name, value) do
    {field, _around} = place = field(page, name)

    cond do
      Document.disabled?(place) ->
        fail("The field #{inspect(name)} is disabled.")

      get(field, "readonly") ->
        fail("The user cannot change the field #{inspect(name)}: it has the attribute readonly.")

      problem = value_problem(field, value) ->
        fail("The field #{inspect(name)} #{problem}")

      true ->
        run(page, {:fill, field.at, value})
    end

    page
  end

  defp value_problem(%{tag: "select"} = field, value) do
    texts =
      for {%{tag: "option"} = option, _around} = place <-
            Accessibility.read(field.children).elements,
          not Document.disabled?(place),
          do: Accessibility.content(option)

    values = value |> List.wrap() |> Enum.map(&to_string/1)
    missing = values -- texts

    cond do
      missing != [] -> "has no option #{inspect(hd(missing))}. Its options are #{names(texts)}."
      length(values) != 1 and get(field, "multiple") == nil -> "takes only one option."
      true -> nil
    end
  end

  defp value_problem(field, value),
    do: value_problem(field, Document.type(field), value)

  defp value_problem(_field, "radio", _value), do: "is a radio button: use click/3."

  defp value_problem(_field, "checkbox", value),
    do: if(not is_boolean(value), do: "is a checkbox: its value is true or false.")

  defp value_problem(_field, "file", value) do
    if not Enum.all?(List.wrap(value), &is_struct(&1, Web.File)), do: "takes a Web.File."
  end

  defp value_problem(_field, type, value) when type in ["number", "range"],
    do: if(not number?(value), do: "takes only a number.")

  defp value_problem(field, _type, value) do
    if length = too_long(field, to_string(value)),
      do: "takes only #{length} characters: it has the attribute maxlength."
  end

  defp number?(value), do: to_string(value) == "" or Validity.number(to_string(value), nil) != nil

  defp too_long(field, text) do
    length = Validity.number(get(field, "maxlength"), nil)
    if length && String.length(text) > length, do: get(field, "maxlength")
  end

  @doc """
  Sends the form of a field, as the user does with the key Enter in it.
  """
  @spec enter(t(), name()) :: t()
  def enter(page, name) do
    {field, _around} = field(page, name)
    run(page, {:enter, field.at})
    page
  end

  @doc "The value of a field: a text, or `true` and `false` for a checkbox or a radio button."
  @spec value(t(), name()) :: String.t() | boolean()
  def value(page, name) do
    {field, _around} = field(page, name)

    if field.tag == "input" and Accessibility.input_type(field) in ["checkbox", "radio"],
      do: get(field, "checked") != nil,
      else: Accessibility.value(field)
  end

  @doc """
  The element with this role and this name. There must be only one.

      assert find(page, "textbox", "Title").description == "A title needs 3 letters."
      assert find(page, "link", "Products").attributes["aria-current"] == "page"
  """
  @spec find(t(), String.t(), name(), keyword()) :: Element.t()
  def find(page, role, name \\ nil, options \\ []),
    do: element(read(page).page, one(page, role, name, options))

  @doc "All the elements with this role, from the first to the last."
  @spec all(t(), String.t(), name()) :: [Element.t()]
  def all(page, role, name \\ nil) do
    view = read(page)
    for place <- found(view, page.within, role, name, []), do: element(view.page, place)
  end

  @doc "The text in an element, with one space between two words."
  @spec text(t(), String.t(), name()) :: String.t()
  def text(page, role, name \\ nil), do: find(page, role, name).text

  @doc """
  Waits until the page has an element with this role and this name.

  ## Options

    * `:text` - the text in the element, as a text or a regular expression.
    * `:timeout` - the time to wait in milliseconds. The default is the one of `assert_receive`
      in `ExUnit`, which is 100.
  """
  @spec assert_has(t(), String.t(), name(), keyword()) :: t()
  def assert_has(page, role, name \\ nil, options \\ []) do
    wait(page, options, fn view ->
      if found(view, page.within, role, name, options) == [],
        do: none(view, page.within, role, name, options)
    end)
  end

  @doc "Waits until the page has no element with this role and this name. See `assert_has/4`."
  @spec refute_has(t(), String.t(), name(), keyword()) :: t()
  def refute_has(page, role, name \\ nil, options \\ []) do
    wait(page, options, fn view ->
      if found(view, page.within, role, name, options) != [],
        do: "The page #{view.url} still has a #{what(role, name, options)}."
    end)
  end

  @doc "The path and the query of the page."
  @spec url(t()) :: String.t()
  def url(page), do: read(page).url

  @doc "The status of the response with the HTML."
  @spec status(t()) :: pos_integer()
  def status(page), do: read(page).status

  @doc "The title of the page."
  @spec title(t()) :: String.t()
  def title(page) do
    title =
      Enum.find(read(page).page.elements, fn {%{tag: tag}, around} ->
        tag == "title" and not Enum.any?(around, &(&1.tag == "svg"))
      end)

    if title, do: title |> elem(0) |> Accessibility.content(), else: ""
  end

  # Runs the check now, and after each change until the time ends.
  defp wait(page, options, check) do
    timeout = options[:timeout] || Application.get_env(:ex_unit, :assert_receive_timeout, 100)
    wait_until(page, check, System.monotonic_time(:millisecond) + timeout)
    page
  end

  defp wait_until(page, check, last) do
    view = read(page)

    if text = check.(view) do
      case Tab.next(page.tab, view.count, last - System.monotonic_time(:millisecond)) do
        :timeout -> fail(text)
        answer -> done(answer) || wait_until(page, check, last)
      end
    end
  end

  defp read(page), do: run(page, :read)

  defp run(page, action), do: page.tab |> Tab.run(action) |> done()

  defp done({:ok, value}), do: value
  defp done({:error, text}), do: fail(text)
  defp done({:fault, kind, reason, stack}), do: :erlang.raise(kind, reason, stack)

  @spec fail(String.t()) :: no_return()
  defp fail(text), do: raise(ExUnit.AssertionError, message: text)

  defp one(page, role, name, options) do
    view = read(page)

    case found(view, page.within, role, name, options) do
      [place] ->
        place

      [] ->
        fail(none(view, page.within, role, name, options))

      places ->
        fail("""
        The page #{view.url} has #{length(places)} elements for a #{what(role, name, options)}. A \
        person with a screen reader cannot know which one is which. Give each one its own name, \
        for example with the name of its row: aria-label="Delete {{product.name}}".
        """)
    end
  end

  defp field(page, name) do
    view = read(page)

    places =
      for {element, _around} = place <- elements(view, page.within),
          Accessibility.field?(element),
          do: place

    case Enum.filter(places, &name?(Accessibility.name(view.page, &1), name)) do
      [place] ->
        place

      [] ->
        fail(
          "The page #{view.url} has no field #{inspect(name)}. Its fields are #{names(Enum.map(places, &Accessibility.name(view.page, &1)))}."
        )

      _places ->
        fail(
          "The page #{view.url} has more than one field #{inspect(name)}. Give each one its own <label>."
        )
    end
  end

  # The elements that a screen reader finds in this part of the page.
  defp elements(view, within) do
    Enum.reduce(within, Document.shown(view.page), fn {role, name}, places ->
      parents =
        for {element, _around} = place <- places,
            match?(view, place, role, name, []),
            do: element.at

      Document.inside(places, parents)
    end)
  end

  defp found(view, within, role, name, options),
    do: view |> elements(within) |> Enum.filter(&match?(view, &1, role, name, options))

  defp match?(view, {element, _around} = place, role, name, options) do
    Accessibility.role(view.page, place) == if(role == "image", do: "img", else: role) and
      name?(Accessibility.name(view.page, place), name) and
      name?(Accessibility.content(element), options[:text])
  end

  defp name?(_text, nil), do: true
  defp name?(text, %Regex{} = name), do: text =~ name
  defp name?(text, name), do: text == name

  defp what(role, name, options) do
    name = if name, do: " #{inspect(name)}", else: ""
    text = if options[:text], do: " with the text #{inspect(options[:text])}", else: ""
    role <> name <> text
  end

  # The text of a failure has the elements that are there.
  defp none(view, within, role, name, options) do
    places = elements(view, within)

    there =
      for {element, _around} = place <- places,
          found = Accessibility.role(view.page, place),
          found not in ["paragraph", "strong", "emphasis", "rowgroup"] do
        name = Accessibility.name(view.page, place)
        text = Accessibility.content(element)

        text =
          if text not in ["", name] and String.length(text) < 60,
            do: " with the text #{inspect(text)}",
            else: ""

        "  #{found} #{inspect(name)}#{text}"
      end

    """
    The page #{view.url} (status #{view.status}) has no #{what(role, name, options)}. It has:

    #{there |> Enum.take(60) |> Enum.join("\n")}
    """
  end

  defp names(names), do: Enum.map_join(names, ", ", &inspect/1)

  defp element(view, {element, _around} = place) do
    %Element{
      role: Accessibility.role(view, place),
      name: Accessibility.name(view, place),
      description: Accessibility.description(view, element),
      text: Accessibility.content(element),
      attributes: Map.new(element.attributes)
    }
  end
end
