defmodule ARIA.Browser.DocumentTest do
  # A value in each part of a document.
  use ARIA.Test.BrowserCase

  alias ARIA.Test.Browser.Pages

  # The values that a change can have.
  @look """
  {
    title: document.title,
    description: $("meta[name=description]").content,
    icon: decodeURIComponent($("link[rel=icon]").href).match(/<text>(.*)<\\/text>/)[1],
    data: JSON.parse($("[type='application/ld+json']").textContent),
    style: getComputedStyle($("#both")).getPropertyValue("--count").trim(),
    current: $("nav [aria-current=page]").textContent,
    header: $("#header button").textContent,
    footer: $("footer").textContent,
    heading: $("h1").textContent,
    form: $("#changes").className,
    button: $("#button").dataset.count,
    option: [$("#select").value, $("#select").selectedOptions[0].textContent],
    text: $("#text").value,
    row: $("#row").className,
    svg: [$("circle").getAttribute("r"), $("svg text").textContent, $("circle").namespaceURI],
    shadow: $("#shadow").shadowRoot.querySelector("b").textContent,
    both: $("#both").className + "|" + $("#both").textContent
  }
  """

  defp look(name, count) do
    %{
      "title" => "#{name} & #{count}",
      "description" => "Page #{name}",
      "icon" => "#{count}",
      "data" => %{"name" => "#{name}</script>", "count" => count},
      "style" => "#{count}",
      "current" => name,
      "header" => "#{count}",
      "footer" => name,
      "heading" => "#{name} #{count}",
      "form" => "n#{count}",
      "button" => "#{count}",
      "option" => if(rem(count, 2) == 0, do: ["#{count}", "y#{count}"], else: ["x", "x"]),
      "text" => "#{count}",
      "row" => "n#{count}",
      "svg" => ["#{count}", "#{count}", "http://www.w3.org/2000/svg"],
      "shadow" => "#{count}",
      "both" => "#{count}|text #{name}"
    }
  end

  for {title, without} <- [
        {"with the last methods", []},
        {"with no streamAppendHTMLUnsafe()", ["Element.prototype.streamAppendHTMLUnsafe"]}
      ] do
    test "#{title}, each value changes, and the document stays" do
      %{url: url} = serve(Pages, without: unquote(without))
      page = open(url <> "/document/a")
      assert eval(page, @look) == look("a", 1)

      eval(
        page,
        "(window.same = 1, $('#free').value = $('#keep').value = $('#query').value = 'typed')"
      )

      children = eval(page, "document.head.childElementCount")

      for count <- 2..3 do
        click(page, "#header button")
        soon(page, "document.title === 'a & #{count}'")
        assert eval(page, @look) == look("a", count)
      end

      # A field keeps its text, but a form with a different tag is a new form.
      fields = "[$('#free').value, $('#keep').value, $('#query').value, $('#initial').value]"
      assert eval(page, fields) == ["", "typed", "typed", "1"]

      # The focus goes to the new field with the same `id`.
      eval(page, "($('#free').focus(), $('#header button').click())")
      soon(page, "document.title === 'a & 4'")
      assert eval(page, "document.activeElement.id") == "free"

      for name <- ["b", "c"] do
        click(page, "#link-#{name}")
        soon(page, "document.title === '#{name} & 1'")
        assert eval(page, @look) == look(name, 1)
      end

      assert eval(page, "[window.same, document.head.childElementCount]") == [1, children]
      assert eval(page, "$$('body > template').length") == 0
      assert errors(page) == []
    end
  end
end
