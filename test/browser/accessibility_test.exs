defmodule ARIA.Browser.AccessibilityTest do
  # The library computes the role and the name of an element as the browser does.
  use ARIA.Test.BrowserCase

  alias ARIA.Accessibility
  alias ARIA.HTML

  @html File.read!("test/support/accessibility.html")

  defmodule Page do
    @moduledoc false
    @behaviour Plug

    import Plug.Conn

    @impl Plug
    def init(options), do: options

    @impl Plug
    def call(conn, _options) do
      html = :persistent_term.get(__MODULE__)
      conn |> put_resp_content_type("text/html") |> send_resp(200, html)
    end
  end

  # Each element gets the attribute `data-number`, from the last one: the places before it stay.
  defp put_numbers(elements) do
    Enum.reduce(elements, @html, fn {%{at: at, tag: tag}, _around}, html ->
      size = byte_size(@html) - at + byte_size(tag)
      <<before::binary-size(^size), rest::binary>> = html
      ~s(#{before} data-number="#{at}"#{rest})
    end)
  end

  test "the roles and the names are the ones of the browser" do
    page = @html |> HTML.parse() |> Accessibility.read()
    elements = Enum.sort_by(page.elements, fn {element, _around} -> element.at end)
    :persistent_term.put(Page, put_numbers(elements))
    tab = load(serve(Page).url)
    soon(tab, "document.readyState === 'complete'")

    different =
      for {element, _around} = place <- elements,
          role = Accessibility.role(page, place),
          name = Accessibility.name(page, place),
          name != "" and not different?(kind(), element.tag, role, name),
          hidden? <- [Accessibility.hidden?(place)],
          found?(tab, Integer.to_string(element.at), role, name, hidden?) == hidden?,
          do: {element.line, role, name}

    assert different == []
  end

  # The browser makes its tree for a screen reader after the page: an element can come late.
  defp found?(tab, number, role, name, hidden?) do
    Enum.any?(1..if(hidden?, do: 1, else: 100), fn _time ->
      Enum.any?(roles(role), &(number in numbers(tab, [number], {&1, name})))
    end)
  end

  # WAI-ARIA 1.3 has the two names.
  defp roles("img"), do: ["img", "image"]
  defp roles(role), do: [role]

  # The command of the browser does not go into a shadow root.
  defp different?(_browser, _tag, _role, "Buy now"), do: true
  # HTML has no role for this element. A screen reader tells it as a button.
  defp different?(_browser, "summary", _role, _name), do: true
  # The browser gives these names only for a screen reader that asks.
  defp different?(_browser, _tag, role, _name) when role in ["option", "row"], do: true
  defp different?(browser, _tag, "figure", _name), do: browser != "firefox"
  # The browser has its own text.
  defp different?("firefox", _tag, "button", "Submit"), do: true
  # The browser does not tell about the picture in a button.
  defp different?("chrome", "svg", _role, _name), do: true
  # The version for GTK.
  defp different?("webkit", _tag, _role, name) when name in ["An icon", "Kind", "With a list"],
    do: true

  defp different?("webkit", _tag, role, _name),
    do: role in ["cell", "columnheader", "rowheader", "tab", "tablist"]

  defp different?(_browser, _tag, _role, _name), do: false
end
