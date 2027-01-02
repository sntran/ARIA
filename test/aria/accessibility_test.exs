defmodule ARIA.AccessibilityTest do
  # The warnings of a template, and the faults of a complete page.
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias ARIA.Accessibility
  alias ARIA.HTML

  # The warnings of a template, with their lines.
  defp warnings(template) do
    code = "import ARIA.Template\nfn value, x ->\n_ = {value, x}\n~HTML'''\n#{template}\n'''\nend"

    text = capture_io(:stderr, fn -> Code.eval_string(code, [], file: "page.ex") end)

    for [warning, line] <-
          Regex.scan(~r/warning: (.*?)\n.*?page\.ex:(\d+)/s, text, capture: :all_but_first),
        do: {String.to_integer(line) - 4, warning}
  end

  defp faults(html), do: html |> HTML.parse() |> Accessibility.faults()

  describe "a template gives a warning for" do
    test "a picture with no alt" do
      assert [{2, ~s(<img> needs a text in the attribute alt.) <> _}] =
               warnings("<p>\n<img src='/a.png'></p>")

      for attributes <- [
            ~s(alt=""),
            ~s(alt="{{value}}"),
            ~s(aria-label="Tea"),
            ~s(role="none"),
            "aria-hidden=true"
          ],
          do: assert(warnings("<img src='/a.png' #{attributes}>") == [])
    end

    test "a field with no label" do
      text = "needs a <label>. A placeholder is not a name: it goes away when the user types."

      assert warnings(~s(<form><input name="q" placeholder="Search"></form>)) == [
               {1, ~s(<input name="q"> #{text})}
             ]

      assert warnings("<form>\n\n<select name='{{value}}'></select></form>") == [
               {3, ~s(<select name="{{…}}"> #{text})}
             ]

      assert warnings("<p><textarea></textarea><input type=password><input type=date></p>")
             |> length() == 3

      for field <- [
            "<label>Name <input></label>",
            "<label for=a>Name</label><input id=a>",
            "<label for='{{value}}'>Name</label><input id='{{value}}'>",
            "<label>{{value}}<input></label>",
            "<input aria-label='Name'>",
            "<input aria-labelledby='other'>",
            "<input aria-labelledby='{{value}}'>",
            "<input title='{{value}}'>",
            "<input type=hidden>",
            "<input type=submit><input type=reset>",
            "<input type=button value=Save>",
            # A label of a different template can be around the field, or can have its id.
            "<input id=a>"
          ],
          do: assert({field, warnings("<form>#{field}</form>")} == {field, []})

      assert warnings("<input name=q>") == []
      assert warnings("<label></label><p><label><input></label></p>") |> length() == 1
    end

    test "a control with no name" do
      assert [{1, ~s(<button name="more" value="{{…}}"> needs a name for a screen reader) <> _}] =
               warnings(
                 ~s(<button name="more" value="{{value.id}}"><svg><path d="M0 0"/></svg></button>)
               )

      assert length(warnings(~s(<a href="/"><img src="a.png" alt=""></a>))) == 1
      assert length(warnings("<input type='image' alt='Send'><input type='button'>")) == 1
      assert length(warnings("<div role='button' tabindex='0'><i class='icon'></i></div>")) == 1
      assert length(warnings("<dialog></dialog><iframe src='/'></iframe><p role='img'></p>")) == 3
      assert length(warnings("<p><progress></progress></p><p><meter id=a></meter></p>")) == 1

      for control <- [
            "<button>{{value}}</button>",
            "<button><%= value %></button>",
            "<button><%= if x do %>Save<% end %></button>",
            "<button><svg><title>Save</title></svg></button>",
            "<button><img src=a alt=Save></button>",
            "<button aria-label='{{value}}'></button>",
            "<button title=Save></button>",
            "<button><slot></slot></button>",
            "<x-a><template shadowrootmode=open><button><slot name=b></slot></button></template>{{value}}</x-a>",
            "<button <%= value %>></button>",
            "<a id=top></a>",
            "<dialog aria-labelledby=other></dialog>",
            "<iframe title=Map></iframe>"
          ],
          do: assert({control, warnings(control)} == {control, []})
    end

    test "a page with no language" do
      assert [{2, "<html> needs the language of the page" <> _}] =
               warnings("<!doctype html>\n<html><body></body></html>")

      assert length(warnings("<html lang></html>")) == 1
      assert warnings("<html lang='{{value}}'></html>") == []
    end

    test "an attribute, a role, or a value that WAI-ARIA does not have" do
      assert warnings("<p aria-labeledby='a'></p>") ==
               [
                 {1,
                  "There is no attribute aria-labeledby in WAI-ARIA. Did you mean aria-labelledby?"}
               ]

      assert warnings("<p aria-color='{{value}}'></p>") == [
               {1, "There is no attribute aria-color in WAI-ARIA."}
             ]

      assert warnings("<p role='buton'></p>") == [
               {1, ~s(There is no role "buton" in WAI-ARIA. Did you mean button?)}
             ]

      assert warnings("<p aria-expanded></p>") ==
               [{1, ~s(aria-expanded="" is not correct. Its values are true, false, undefined.)}]

      for attribute <- [
            "role='doc-index'",
            "role='{{value}}'",
            "role='image img'",
            "aria-live='polite'",
            "aria-busy='{{x}}'",
            "aria-level='2'",
            "aria-controls='other'"
          ],
          do:
            assert(
              {attribute, warnings("<p #{attribute} aria-label='a'></p>")} == {attribute, []}
            )
    end
  end

  test "a warning has the line of its element after a value or a condition with more lines" do
    template = """
    <p>{{Enum.map(
      [1, 2],
      fn n -> n end
    )}}</p>
    <img src="a">
    <%= if value ==
      1 do %>
      <img src="b">
    <% else %>
      <!-- {{ -->
      <img src="{{value}}">
    <% end %>
    """

    assert Enum.map(warnings(template), &elem(&1, 0)) == [5, 8, 11]
  end

  test "a name has the values of the fields and the pictures in it" do
    names = fn html ->
      page = "<main>#{html}</main>" |> HTML.parse() |> Accessibility.read()

      for {element, _} = place <- page.elements,
          role = Accessibility.role(page, place),
          role not in ["main", "option"],
          do: {role, Accessibility.name(page, place), element.tag}
    end

    fields = """
    <label><input type=checkbox aria-label=First> After <textarea>\n5 &amp; 6</textarea>
    <select><option>a<option selected>b<option selected>c</select> minutes <input value=x></label>
    """

    assert names.(fields) == [
             {"checkbox", "First", "input"},
             {"textbox", "First After c minutes x", "textarea"},
             {"combobox", "First After 5 & 6 minutes x", "select"},
             {"textbox", "First After 5 & 6 c minutes", "input"}
           ]

    assert [_, {"button", "1 a b", "button"} | _] =
             names.(
               "<select aria-label=a></select><button><input value=1> <select multiple><option selected>a<option selected>b</select><select></select></button>"
             )

    for {html, name} <- [
          {"a<br>b", "a b"},
          {"a<img src=x alt=b>c", "a b c"},
          {"a<svg role=img><title>b</title></svg>c", "a b c"},
          {"a<b aria-label=b></b>c", "a b c"},
          {"a<input value=b>c", "a b c"},
          {"a<b>b</b>c", "abc"}
        ],
        do: assert({"button", name, "button"} in names.("<button>#{html}</button>"))

    assert names.("<label>a<input>b</label>") == [{"textbox", "a b", "input"}]
    assert names.("<select size=1></select>") == [{"combobox", "", "select"}]

    assert names.("<article><aside></aside><aside title=a></aside></article><aside></aside>") ==
             [
               {"article", "", "article"},
               {"complementary", "a", "aside"},
               {"complementary", "", "aside"}
             ]

    assert names.("<input type=image src=a title=Go><input type=image src=a>") ==
             [{"button", "Go", "input"}, {"button", "Submit", "input"}]

    assert names.(
             ~s(<img alt="" title="a"><p role="presentation"></p><p role="none">a</p><select size="3"></select>)
           ) ==
             [{"img", "a", "img"}, {"listbox", "", "select"}]
  end

  # A test with a browser compares the same page with the roles and the names of the browser.
  test "the roles and the names of a page" do
    page =
      "test/support/accessibility.html" |> File.read!() |> HTML.parse() |> Accessibility.read()

    found =
      for {element, _around} = place <- page.elements,
          not Accessibility.hidden?(place),
          role = Accessibility.role(page, place),
          do: "#{element.line} #{role} #{Accessibility.name(page, place)}" |> String.trim()

    assert found ==
             "test/support/accessibility.txt" |> File.read!() |> String.split("\n", trim: true)
  end

  test "a complete page has no unknown part" do
    assert faults("<form><input id=a></form>") == [
             {1,
              ~s(<input id="a"> needs a <label>. A placeholder is not a name: it goes away when the user types.)}
           ]

    assert faults("<input name=a>") |> length() == 1

    assert faults("<label for=b>B</label>") == [
             {1, ~s(for="b": there is no element with the id "b".)}
           ]

    assert faults("<p id=c></p><p aria-describedby='c\n d'></p>") |> length() == 1
    assert faults("<p id=c></p><p aria-describedby='c c'></p>") == []
    # The user cannot find an element that is hidden.
    assert faults("<dialog id=d><button></button></dialog><div hidden><a href=a></a></div>") == []
    assert faults("<details><summary>More</summary><button></button></details>") == []

    assert faults("<details open><summary>More</summary><button></button></details>") |> length() ==
             1

    shadow =
      &"<x-a><template shadowrootmode=open><button><slot></slot></button></template>#{&1}</x-a>"

    assert faults(shadow.("Save")) == []
    assert faults(shadow.("")) |> length() == 1
  end

  test "an attribute of WAI-ARIA has the text true or false" do
    html = fn template, value ->
      {template, _} = Code.eval_string("import ARIA.Template\n~HTML|#{template}|", value: value)
      template |> ARIA.Template.to_iodata() |> IO.iodata_to_binary()
    end

    for name <- ["aria-expanded", "aria-current", "aria-pressed", "draggable", "spellcheck"] do
      assert html.("<p #{name}='{{value}}'></p>", false) == ~s(<p #{name}="false"></p>)
      assert html.("<p #{name}='{{value}}'></p>", true) == ~s(<p #{name}="true"></p>)
      assert html.("<p #{name}='{{value}}'></p>", nil) == "<p></p>"
      assert html.("<p #{name}='{{value}}'></p>", "page") == ~s(<p #{name}="page"></p>)
      assert html.("<p #{name}='{{initial(value)}}'></p>", false) == ~s(<p #{name}="false"></p>)
    end

    assert html.("<p aria-label='{{value}}' hidden='{{value}}'></p>", false) == "<p></p>"
  end
end
