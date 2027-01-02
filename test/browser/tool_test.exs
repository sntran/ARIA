defmodule ARIA.Browser.ToolTest do
  # `ARIA.Test` does the same as a browser.
  use ARIA.Test.BrowserCase

  alias ARIA.Accessibility
  alias ARIA.HTML
  alias ARIA.Test, as: Tool
  alias ARIA.Test.Document
  alias ARIA.Test.Site
  alias ARIA.Test.Static
  alias ARIA.Test.Validity

  defmodule Page do
    @moduledoc false
    @behaviour Plug

    @impl Plug
    def init(options), do: options

    @impl Plug
    def call(conn, _options), do: Static.html(conn, :persistent_term.get(__MODULE__))
  end

  # The steps of a user. A field of the browser gets its value with an event, as from a key.
  defp step({:fill, name, value}, {page, tool}) do
    eval(page, """
    ((name, value) => {
      const label = $$("label").find((label) => label.textContent.trim().startsWith(name));
      const field = label.control;
      const values = [value].flat();
      if (field.options) for (const option of field.options) option.selected = values.includes(option.text);
      else if (field.type === "checkbox") field.checked = value;
      else field.value = value;
      field.dispatchEvent(new Event("input", { bubbles: true }));
    })(#{JSON.encode!(name)}, #{JSON.encode!(value)})
    """)

    {page, Tool.fill(tool, name, value)}
  end

  defp step({:click, role, name}, {page, tool}) do
    click(page, {role, name})
    {page, Tool.click(tool, role, name)}
  end

  @state ~S"""
  JSON.stringify([
    location.pathname + location.search,
    document.title,
    $$("output, p, h1").map((element) => element.textContent.trim().replace(/\s+/g, " ")),
    $$("label").map(({ control: field }) =>
      ["checkbox", "radio"].includes(field.type) ? field.checked
      : field.options ? [...field.selectedOptions].map((option) => option.text).join(" ")
      : field.value),
  ])
  """

  # The same of the tool.
  defp state(tool) do
    %{elements: elements} = page = :sys.get_state(tool.tab).document.page

    texts =
      for {%{tag: tag} = element, _around} when tag in ["output", "p", "h1"] <- elements,
          do: Accessibility.content(element)

    values =
      for {%{tag: tag}, around} = place when tag in ["input", "select", "textarea"] <- elements,
          Enum.any?(around, &(&1.tag == "label")),
          do: Tool.value(tool, Accessibility.name(page, place))

    JSON.encode!([Tool.url(tool), Tool.title(tool), texts, values])
  end

  for {title, path, steps} <- [
        {"a form", "/controls",
         [
           {:click, "button", "Send"},
           {:fill, "Text", "b & c"},
           {:fill, "More", "two\nlines"},
           {:fill, "Kind", "Three"},
           {:fill, "Many", ["A", "C"]},
           {:fill, "I agree", true},
           {:fill, "News", false},
           {:click, "radio", "Small"},
           {:fill, "Far", "7"},
           {:click, "button", "Send"},
           {:click, "button", "Ask"},
           {:click, "button", "Send and empty"},
           {:click, "button", "Send"},
           {:fill, "Kind", "One"},
           {:click, "checkbox", "I agree"},
           {:click, "button", "Reset"},
           {:click, "button", "Send"}
         ]},
        {"a search", "/finder?q=a&page=1",
         [
           {:fill, "Text", "b"},
           {:fill, "More", "c d"},
           {:fill, "Kind", "b"},
           {:click, "checkbox", "New"},
           {:click, "radio", "Small"},
           {:click, "button", "Go"},
           {:click, "link", "Tea"},
           {:fill, "Text", "e"},
           {:click, "link", "Controls"},
           {:click, "button", "Send"}
         ]}
      ] do
    test "the steps of #{title} give the same page" do
      page = open(serve(Site).url <> unquote(path))
      tool = Tool.open(Site, unquote(path))

      Enum.reduce(unquote(Macro.escape(steps)), {page, tool}, fn step, pages ->
        {page, tool} = step(step, pages)
        expected = state(tool)
        soon(page, "#{@state} === #{JSON.encode!(expected)}")
        assert {step, eval(page, @state)} == {step, expected}
        {page, tool}
      end)
    end
  end

  @values for(
            {attributes, values} <- [
              {~s(type="email"),
               [
                 "a",
                 "a@",
                 "a@b",
                 "a@b.c",
                 "a.b+c@example.com",
                 "a b@c",
                 "@b",
                 "a@-b.c",
                 "a@b..c",
                 "é@b.c"
               ]},
              {~s(type="url"), ["a", "https://a", "a:b", "http://", "//a", "mailto:a@b"]},
              {~s(type="tel" pattern="[0-9]+"), ["1", "a", "1a", ""]},
              {~s(pattern="a|bc"), ["a", "bc", "ab", "abc", "A"]},
              {~s(pattern="[A-Z]{2}[0-9]{1,3}"), ["AB1", "AB1234", "ab1"]},
              {~s(required pattern="a*"), ["", "a", "b"]},
              {~s(type="number"), ["1", "1.5", "-2", "1e2", ""]},
              {~s(type="number" min="1" step="2"), ["0", "1", "2", "3", "3.5"]},
              {~s(type="number" max="5" step="0.1"), ["0.3", "0.35", "5", "5.1"]},
              {~s(type="number" step="any" min="0.5"), ["0.4", "0.77"]},
              {~s(type="number" value="0.5"), ["1", "1.5", "0.5"]},
              {~s(type="date" min="2026-01-02" max="2026-02-01"),
               ["2026-01-01", "2026-01-02", "2026-02-01", "2026-02-02"]},
              {~s(type="time" min="09:00"), ["08:59", "09:00"]},
              {~s(type="date" required), ["", "2026-01-01"]},
              {~s(required readonly), [""]},
              {~s(required disabled), [""]}
            ],
            value <- values,
            do: {attributes, value}
          )

  test "the same values are not correct" do
    fields =
      for {{attributes, _value}, index} <- Enum.with_index(@values),
          do: ~s(<input id="f#{index}" #{attributes}>)

    html = "<form>#{fields}</form>"
    :persistent_term.put(Page, html)
    page = load(serve(Page).url)
    soon(page, "$('form')?.elements.length === #{length(@values)}")

    faults =
      eval(page, """
      JSON.stringify(#{JSON.encode!(Enum.map(@values, &elem(&1, 1)))}.map((value, index) => {
        const field = document.getElementById("f" + index);
        field.value = value;
        if (!field.willValidate) return null;
        for (const name in field.validity) if (name !== "valid" && field.validity[name]) return name;
        return null;
      }))
      """)

    different =
      for {{attributes, value}, browser} <- Enum.zip(@values, JSON.decode!(faults)),
          tool = fault(attributes, value),
          tool != browser,
          do: {attributes, value, browser, tool}

    assert different == []
  end

  # The name of the fault, or `nil`.
  defp fault(attributes, value) do
    document = Document.new("<form><input #{attributes}></form>")

    [{field, _around}] =
      for {%{tag: "input"}, _around} = place <- document.page.elements, do: place

    %{page: page} = Document.fill(document, field, value)
    [{form, _around}] = for {%HTML{tag: "form"}, _around} = place <- page.elements, do: place

    case Validity.faults(page, form) do
      [] -> nil
      [{_name, fault}] -> fault
    end
  end
end
