defmodule ARIA.TestTest do
  # The tool for the tests of a user.
  use ExUnit.Case, async: true

  import ARIA.Test

  # A fault of a page has a report in the log.
  @moduletag :capture_log

  alias ARIA.Test.Controls
  alias ARIA.Test.Late
  alias ARIA.Test.Site
  alias ARIA.Test.Static
  alias ARIA.Test.Tab
  alias ExUnit.AssertionError
  alias Web.File

  # A page with this content, and with no script.
  defp static(html, options \\ []), do: open({Static, html}, "/", [check: false] ++ options)

  defp failure(action), do: assert_raise(AssertionError, action).message

  describe "the fields of a form" do
    for script <- [true, false] do
      test "each control has its value, with script: #{script}" do
        page = open(Controls, "/?a=1", script: unquote(script))
        assert url(page) == "/?a=1"
        assert title(page) == "Controls"
        assert status(page) == 200
        assert text(page, "status", "Sent") == "?a=1"

        click(page, "button", "Send")

        assert text(page, "status", "Sent") ==
                 "far=f kind=2 locked=x more=first news=yes send=1 size=M text=a"

        fill(page, "Text", "b")
        fill(page, "More", "two\nlines")
        fill(page, "Kind", "Three")
        fill(page, "Many", ["A", "C"])
        fill(page, "I agree", true)
        fill(page, "News", false)
        click(page, "radio", "Small")
        fill(page, "Far", 7)

        assert for(name <- ["Text", "More", "Kind", "Many"], do: value(page, name)) ==
                 ["b", "two\nlines", "Three", "A C"]

        assert for(name <- ["I agree", "News", "Small", "Medium"], do: value(page, name)) ==
                 [true, false, true, false]

        assert page == click(page, "button", "Send")

        assert text(page, "status", "Sent") ==
                 "agree=on far=7 kind=Three locked=x many[]=A,C more=two lines send=1 size=S text=b"
      end
    end

    test "a reset gives the values from before, and keeps a new text of the server" do
      page = open(Controls, "/")
      click(page, "button", "Send")
      fill(page, "Text", "b")
      fill(page, "Kind", "One")
      click(page, "checkbox", "I agree")
      click(page, "checkbox", "News")
      click(page, "button", "Send and empty")
      assert text(page, "status", "Sent") =~ "agree=on far=f kind=1 locked=x more=first reset=1"
      assert value(page, "Text") == "a"
      assert value(page, "Kind") == "Two 2"
      assert value(page, "I agree") == false
      assert value(page, "News") == true

      fill(page, "More", "c")
      click(page, "button", "Reset")
      assert value(page, "More") == "first"
    end

    test "the key Enter sends the first button, and a command sends its value" do
      page = open(Controls, "/")
      fill(page, "Text", "b")
      enter(page, "Text")
      assert text(page, "status") =~ "send=1"
      click(page, "button", "Ask")
      assert text(page, "status") == "ask=5"

      assert failure(fn -> enter(page, "More") end) =~ "makes a new line"
      page = open(Controls, "/", script: false)
      assert failure(fn -> click(page, "button", "Ask") end) =~ "With no script"
    end

    test "a file" do
      file = File.new(["12345"], "a.txt")
      html = ~s(<label>File <input type="file" name="file" required></label><button>Send</button>)

      page = static(~s(<form method="post" enctype="multipart/form-data">#{html}</form>))
      assert failure(fn -> click(page, "button", "Send") end) =~ ~s("File": valueMissing)
      fill(page, "File", file)
      click(page, "button", "Send")
      assert text(page, "paragraph") =~ ~r/name="file"; filename="a.txt".* 12345 /

      # With no `enctype`, the browser sends only the name.
      page = static(~s(<form method="post">#{html}</form>))
      fill(page, "File", file)
      click(page, "button", "Send")
      assert text(page, "paragraph") == "POST /? file=a.txt"
      assert failure(fn -> fill(static(html), "File", "a.txt") end) =~ "takes a Web.File"

      page =
        static(
          ~s(<form method="post" enctype="multipart/form-data"><input name="a"><input type="file" name="file"><button>Send</button></form>)
        )

      click(page, "button", "Send")
      assert text(page, "paragraph") =~ ~s(name="file"; filename="")
    end

    test "a file of a form with no enctype, in a page of ARIA.Live" do
      page = open(Controls, "/")
      fill(page, "File", file = File.new(["12345"], "a.txt"))
      click(page, "button", "Upload")
      assert text(page, "status", "Sent") == "file=a.txt/5 note="
      page = open(Controls, "/", script: false)
      fill(page, "File", file)
      click(page, "button", "Upload")
      assert text(page, "status", "Sent") == "file=a.txt note="
    end

    test "the radio buttons with the same name, and the ones with no name" do
      radio = &~s(<input type="radio" name="#{&1}" value="#{&2}" aria-label="#{&2}">)
      field = ~s(<input name="a" aria-label="Text" value="t">)

      buttons =
        for {name, value} <- [a: 1, a: 2, b: 3, b: 4, "": 5, "": 6], do: radio.(name, value)

      page = static("<form>#{buttons}#{field}<button>Send</button></form>")
      for name <- ~w(1 3 5 6 2), do: click(page, "radio", name)
      assert for(name <- ~w(1 2 3 4 5 6), value(page, name), do: name) == ~w(2 3 5 6)
      click(page, "button", "Send")
      assert text(page, "paragraph") == "GET /?a=2&b=3&a=t"
    end
  end

  describe "the browser does not send" do
    for {field, value, fault} <- [
          {~s(required), "", "valueMissing"},
          {~s(type="email"), "a@", "typeMismatch"},
          {~s(type="url"), "a", "typeMismatch"},
          {~s(pattern="[A-Z]{2}"), "ABC", "patternMismatch"},
          {~s(pattern="[A-Z]{2}"), "AB\n", "patternMismatch"},
          {~s(minlength="3"), "ab", "tooShort"},
          {~s(type="number" min="2"), 1, "rangeUnderflow"},
          {~s(type="number" max="2"), 3, "rangeOverflow"},
          {~s(type="number"), 1.5, "stepMismatch"},
          {~s(type="number" min="1" step="2"), 2, "stepMismatch"},
          {~s(type="number" value="0.5"), 1, "stepMismatch"},
          {~s(type="date" min="2026-01-02"), ~D[2026-01-01], "rangeUnderflow"},
          {~s(type="date" max="2026-01-02"), ~D[2026-01-03], "rangeOverflow"}
        ] do
      test "#{field} with #{inspect(value)}" do
        page =
          static(
            ~s(<form><label>A <input name="a" #{unquote(field)}></label><button>B</button></form>)
          )

        fill(page, "A", unquote(Macro.escape(value)))
        assert failure(fn -> click(page, "button", "B") end) =~ ~s("A": #{unquote(fault)})
      end
    end

    for {field, value} <- [
          {~s(type="email" required), "a.b+c@example.com"},
          {~s(type="url"), "https://example.com"},
          {~s(pattern="[A-Z]{2}"), "AB"},
          {~s(pattern="[A-Z]{2}"), ""},
          # Erlang cannot read this pattern.
          {~s(pattern="\\u{62}"), "a"},
          {~s(minlength="3"), "abc"},
          {~s(type="number" min="1" max="5" step="2"), 5},
          {~s(type="number" step="any"), 1.23},
          {~s(type="number" step="0.1"), 0.3},
          {~s(type="date" min="2026-01-02" max="2026-01-02"), ~D[2026-01-02]}
        ] do
      test "but sends #{field} with #{inspect(value)}" do
        page =
          static(
            ~s(<form><label>A <input name="a" #{unquote(field)}></label><button>B</button></form>)
          )

        fill(page, "A", unquote(Macro.escape(value)))
        click(page, "button", "B")
        assert text(page, "paragraph") =~ "GET /?a="
      end
    end

    test "a checkbox, a radio button, and a list with no value" do
      html = ~s"""
      <form>
        <label><input type="checkbox" name="a" required> A</label>
        <label><input type="radio" name="b" value="1" required> B</label>
        <label><input type="radio" name="b" value="2"> C</label>
        <label>D <select name="d" required><option value="">None</option><option>E</option></select></label>
        <label>F <input name="f" required readonly></label>
        <label>G <input name="g" required disabled></label>
        <button>Send</button>
        <button formnovalidate name="draft" value="1">Draft</button>
      </form>
      """

      page = static(html)
      text = failure(fn -> click(page, "button", "Send") end)
      assert text =~ "The browser does not send the form. These fields are not correct:"
      for name <- ["A", "B", "C", "D"], do: assert(text =~ ~s("#{name}": valueMissing))
      refute text =~ ~s("F")
      refute text =~ ~s("G")
      click(page, "button", "Draft")
      assert text(page, "paragraph") == "GET /?d=&f=&draft=1"

      page = static(html)
      click(page, "checkbox", "A")
      click(page, "radio", "C")
      fill(page, "D", "E")
      click(page, "button", "Send")
      assert text(page, "paragraph") == "GET /?a=on&b=2&d=E&f="
    end

    test "but a form with novalidate" do
      page =
        static(
          ~s(<form novalidate><input name="a" aria-label="A" required><button>B</button></form>)
        )

      enter(page, "A")
      assert text(page, "paragraph") == "GET /?a="
    end
  end

  describe "a control that does nothing tells why:" do
    test "the key Enter" do
      assert failure(fn -> enter(static(~s(<input aria-label="A">)), "A") end) =~ "no form"
      two = ~s(<input name="a" aria-label="A"><input name="b" aria-label="B">)
      text = "With no button and more than one field, the key Enter does not send a form."
      assert failure(fn -> enter(static("<form>#{two}</form>"), "A") end) =~ text
      button = ~s(<input type="submit" disabled value="B">)
      assert failure(fn -> enter(static("<form>#{two}#{button}</form>"), "A") end) =~ "disabled"

      page =
        static(
          ~s(<form action="/to?x=1"><input name="a" aria-label="A"><input type="hidden" name="c" value="1"></form>)
        )

      enter(page, "A")
      assert text(page, "paragraph") == "GET /to?a=&c=1"
    end

    test "a button" do
      for {html, text} <- [
            {"<button>B</button>", "no form and no command"},
            {~s(<form><button type="button">B</button></form>), "no form and no command"},
            {~s(<form><button command="--b" commandfor="a">B</button></form>), ~s(type="button")},
            {~s(<form><button command="--b">B</button></form>), ~s(type="button")},
            {~s(<form><button commandfor="a">B</button></form>), ~s(type="button")},
            {~s(<button command="--b">B</button>), "commandfor"},
            {~s(<button command="--b" commandfor="a">B</button>), ~s(the id "a")},
            {~s(<button id="a" command="open" commandfor="a">B</button>), ~s(no command "open")},
            {"<button disabled>B</button>", "is disabled"},
            {~s(<a href="/b" download role="button">B</a>), "is a download"},
            {~s(<fieldset disabled><button>B</button></fieldset>), "is disabled"},
            {~s(<form method="dialog"><button>B</button></form>), "must be in a <dialog>"}
          ],
          do: assert(failure(fn -> click(static(html), "button", "B") end) =~ text)
    end

    test "a field" do
      for {html, value, text} <- [
            {~s(<input aria-label="A" disabled>), "b", "is disabled"},
            {~s(<input aria-label="A" readonly>), "b", "cannot change"},
            {~s(<input aria-label="A" maxlength="2">), "abc", "only 2 characters"},
            {~s(<input aria-label="A" type="file" multiple>), [File.new([], "a"), "b"],
             "takes a Web.File"},
            {~s(<input aria-label="A" type="number">), "b", "only a number"},
            {~s(<input aria-label="A" type="radio">), true, "use click/3"},
            {~s(<input aria-label="A" type="checkbox">), "b", "true or false"},
            {~s(<select aria-label="A"><option>C</option><option disabled>D</option></select>),
             "D", ~s(Its options are "C".)},
            {~s(<select aria-label="A"><option>C</option><option>D</option></select>), ["C", "D"],
             "only one option"},
            {~s(<input aria-label="B"><textarea aria-label="C"></textarea>), "b",
             ~s(Its fields are "B", "C".)},
            {~s(<input aria-label="A"><input aria-label="A">), "b", "more than one field"}
          ],
          do: assert(failure(fn -> fill(static(html), "A", value) end) =~ text)

      page = static(~s(<input aria-label="A" maxlength="2">))
      assert page |> fill("A", "ab") |> value("A") == "ab"
      page = static(~s(<input type="number" aria-label="A" value="1">))
      assert page |> fill("A", "") |> value("A") == ""
    end
  end

  describe "the parts that open:" do
    test "a modal dialog hides the page around it" do
      html = ~s"""
      <button command="show-modal" commandfor="d">Open</button>
      <dialog id="d" aria-label="Question">
        <p>Delete it?</p>
        <button command="close" commandfor="d">No</button>
        <button command="request-close" commandfor="d">Cancel</button>
        <form method="dialog"><button>Yes</button></form>
      </dialog>
      """

      page = static(html)

      for close <- ["No", "Cancel", "Yes"] do
        refute_has(page, "dialog")
        click(page, "button", "Open")
        assert text(page, "dialog", "Question") == "Delete it? No Cancel Yes"
        refute_has(page, "button", "Open")
        click(page, "button", close)
        assert_has(page, "button", "Open")
      end
    end

    test "a popover" do
      html = ~s"""
      <button popovertarget="a">Menu</button>
      <button popovertarget="a" popovertargetaction="hide">Hide</button>
      <button command="show-popover" commandfor="a">Show</button>
      <button command="hide-popover" commandfor="a">Close</button>
      <button command="toggle-popover" commandfor="a">Toggle</button>
      <div popover id="a"><p>Text</p></div>
      """

      page = static(html)

      for {name, open?} <-
            [{"Menu", true}, {"Menu", false}, {"Show", true}, {"Hide", false}] ++
              [{"Toggle", true}, {"Show", true}, {"Close", false}] do
        click(page, "button", name)
        assert all(page, "paragraph") != [] == open?
      end
    end

    test "the details, with one open for each name" do
      html = ~s"""
      <details><summary>A</summary><p>1</p></details>
      <details name="n" open><summary>B</summary><p>2</p></details>
      <details name="n"><summary>C</summary><p>3</p></details>
      """

      page = static(html)
      texts = fn -> for(element <- all(page, "paragraph"), do: element.text) end
      assert texts.() == ["2"]
      click(page, "button", "A")
      assert texts.() == ["1", "2"]
      click(page, "button", "C")
      assert texts.() == ["1", "3"]
      click(page, "button", "C")
      assert texts.() == ["1"]
    end
  end

  describe "the requests" do
    test "a link, a redirect, and a form keep the cookies" do
      plug = fn conn ->
        conn = Plug.Conn.fetch_cookies(conn)

        case conn.request_path do
          "/" ->
            conn
            |> Plug.Conn.put_resp_cookie("a", "1")
            |> Plug.Conn.put_resp_cookie("b", "2")
            |> Static.html(~s(<a href="/go">Go</a>))

          "/go" ->
            conn |> Plug.Conn.delete_resp_cookie("a") |> redirect(302, "/end?x=1")

          "/end" ->
            Static.html(
              conn,
              ~s(<p>#{inspect(conn.cookies)}</p><form method="post" action="/post"><button name="n" value="1">Post</button></form>),
              404
            )

          "/post" ->
            redirect(conn, 307, "/again")

          "/again" ->
            {:ok, body, conn} = Plug.Conn.read_body(conn)

            Static.html(
              conn,
              "<p>#{conn.method} #{body} #{Plug.Conn.get_req_header(conn, "sec-fetch-site")}</p>"
            )
        end
      end

      page = static(plug)
      click(page, "link", "Go")
      assert url(page) == "/end?x=1"
      assert status(page) == 404
      assert text(page, "paragraph") == ~s(%{"b" => "2"})
      click(page, "button", "Post")
      assert url(page) == "/again"
      assert text(page, "paragraph") == "POST n=1 same-origin"
    end

    test "that go to a different site, go in a circle, or have no response" do
      # Only the status of a redirect uses the header `location`.
      created =
        &(&1 |> Plug.Conn.put_resp_header("location", "/b") |> Static.html("<p>A</p>", 201))

      page = static(created)
      assert {url(page), status(page), text(page, "paragraph")} == {"/", 201, "A"}

      page =
        static(
          ~s(<a href="https://example.com/a">A</a><a href="#main">B</a><a href="/?x#main">C</a>)
        )

      assert failure(fn -> click(page, "link", "A") end) =~ "https://example.com/a"
      click(page, "link", "B")
      assert url(page) == "/"
      click(page, "link", "C")
      assert text(page, "paragraph") == "GET /?x"

      for status <- [302, 307] do
        assert failure(fn -> static(&redirect(&1, status, "/")) end) =~ "more than 20 redirects"
      end

      assert failure(fn -> static(& &1) end) =~ "no response to GET /"
    end

    test "get the connection of the test, and its session goes into the cookie" do
      options = Plug.Session.init(store: :cookie, key: "s", signing_salt: "salt")
      secret = String.duplicate("s", 64)

      plug = fn conn ->
        conn = Plug.Session.call(conn, options) |> Plug.Conn.fetch_session()
        count = Plug.Conn.get_session(conn, "count") || 0
        conn = Plug.Conn.put_session(conn, "count", count + 1)
        Static.html(conn, ~s(<p>#{conn.assigns.user} #{count}</p><a href="/">Again</a>))
      end

      conn = Plug.Test.conn(:get, "/") |> Plug.Conn.assign(:user, "Ada")
      conn = Plug.Test.init_test_session(%{conn | secret_key_base: secret}, count: 5)
      page = static(plug, conn: conn)
      assert text(page, "paragraph") == "Ada 5"
      click(page, "link", "Again")
      assert text(page, "paragraph") == "Ada 6"
      click(page, "link", "Again")
      assert text(page, "paragraph") == "Ada 7"
    end

    test "a file as the response" do
      path = "test/support/accessibility.html"
      page = static(&Plug.Conn.send_file(&1, 200, path))
      assert_has(page, "heading")
    end

    test "the functions of the connection are the ones of Plug.Test" do
      parent = self()

      static(fn conn ->
        {adapter, state} = conn.adapter
        send(parent, {:conn, adapter.get_http_protocol(state), adapter.get_peer_data(state)})
        send(parent, {:conn, adapter.get_sock_data(state), adapter.get_ssl_data(state)})

        send(
          parent,
          {:inform, adapter.inform(state, 103, []), adapter.upgrade(state, :websocket, [])}
        )

        Static.html(conn, "")
      end)

      assert_received {:conn, :"HTTP/1.1", %{address: {127, 0, 0, 1}}}
      assert_received {:conn, %{address: {127, 0, 0, 1}}, nil}
      assert_received {:inform, :ok, {:error, :not_supported}}
    end
  end

  describe "an element" do
    @html """
    <h1>Shop</h1>
    <ul aria-label="Open"><li>Tea</li><li>Milk</li></ul>
    <ul aria-label="Done"><li>Sugar <button aria-label="Delete sugar">x</button></li></ul>
    <label>Name <input id="n" aria-describedby="e" aria-invalid="true" value="a"></label>
    <p id="e">Write 3 letters.</p>
    <button>Save</button><button>Save</button>
    <img src="a.png" alt="A cup"><p hidden>Hidden</p>
    <svg><title>Icon</title></svg>
    """

    test "has its role, its name, its description, its text, and its attributes" do
      page = static(@html)

      assert %ARIA.Test.Element{
               role: "textbox",
               name: "Name",
               description: "Write 3 letters.",
               attributes: %{"aria-invalid" => "true", "value" => "a"}
             } = find(page, "textbox", "Name")

      assert find(page, "button", ~r/^Delete/).text == "x"
      assert find(page, "image", "A cup").role == "img"
      assert find(page, "listitem", nil, text: "Milk").text == "Milk"
      assert title(page) == "Static"
      assert title(static("")) == "Static"

      assert title(
               open(
                 {Static, &Plug.Conn.send_resp(&1, 200, "<p><svg><title>A</title></svg></p>")},
                 "/",
                 check: false
               )
             ) == ""

      refute_has(page, "paragraph", nil, text: "Hidden")
    end

    test "can be a part of the page" do
      page = static(@html)

      assert for(item <- all(page, "listitem"), do: item.text) == [
               "Tea",
               "Milk",
               "Sugar Delete sugar"
             ]

      done = within(page, "list", "Done")
      assert text(done, "listitem") == "Sugar Delete sugar"
      assert done |> within("listitem") |> text("button") == "x"
      refute_has(done, "heading")
      assert_has(page, "heading", "Shop")
      assert failure(fn -> within(page, "list", "No") end) =~ ~s(has no list "No")
      text = failure(fn -> text(done, "heading") end)
      assert text =~ ~s(listitem "" with the text "Sugar Delete sugar")
      refute text =~ "Tea"
    end

    test "that is not there, or that is there two times, has a clear text" do
      long = String.duplicate("long ", 13)
      page = static(@html <> ~s(<button aria-label="Long">#{long}</button>))
      text = failure(fn -> find(page, "button", "Send") end)
      assert text =~ ~s(The page / (status 200\) has no button "Send". It has:)
      assert text =~ ~s(  textbox "Name"\n)
      assert text =~ ~s(  button "Delete sugar" with the text "x"\n)
      assert text =~ ~s(  button "Save"\n)
      assert text =~ ~s(  button "Long"\n)
      assert failure(fn -> click(page, "button", "Save") end) =~ "has 2 elements for a button"
      wait = [text: "No", timeout: 0]

      assert failure(fn -> assert_has(page, "heading", nil, wait) end) =~
               ~s(heading with the text "No")

      refute_has(page, "heading", nil, wait)
      still = failure(fn -> refute_has(page, "heading", "Shop", timeout: 0) end)
      assert still == ~s(The page / still has a heading "Shop".)
    end

    test "that changes later: the test waits" do
      page = late(Late.init(2, self(), fn [a, b] -> %{a: a, b: b} end))
      assert_received {:resolve, [a, b]}
      assert for(item <- all(page, "listitem"), do: item.text) == ["wait", "wait"]
      a.("one")
      assert_has(page, "listitem", nil, text: "one")
      b.("two")
      assert refute_has(page, "listitem", nil, text: "wait") == page

      assert failure(fn -> assert_has(page, "listitem", nil, text: "three", timeout: 20) end) =~
               "no listitem"
    end
  end

  describe "the faults of a page for a screen reader" do
    test "fail the test when the page opens, and after each change" do
      bad = ~s(<button><img src="a.png"></button>)
      text = failure(fn -> open({Static, bad}, "/a") end)
      assert text =~ "A person with a screen reader cannot use the page /a:"
      assert text =~ "  * <img> needs"
      assert open({Static, bad}, "/a", check: false)

      page =
        open(
          {Static,
           &Static.html(&1, if(&1.query_string == "", do: ~s(<a href="?b">B</a>), else: bad))},
          "/"
        )

      assert failure(fn -> click(page, "link", "B") end) =~ "cannot use the page /?b"
    end

    test "fail it after a change that comes later" do
      page = late(Late.init(1, self(), fn [a] -> %{a: a} end))
      assert_received {:resolve, [resolve]}
      resolve.(ARIA.Template.raw(~s(<img src="a.png">)))
      assert failure(fn -> refute_has(page, "listitem", nil, text: "wait") end) =~ "<img> needs"
    end
  end

  describe "a page with links and a search" do
    test "goes to a different URL in the same process" do
      page = open(Site, "/finder")
      process = process(page)
      click(page, "link", "Tea")
      assert url(page) == "/finder/tea?q=tea&new=on&size=l"
      assert title(page) == "tea"
      assert text(page, "heading") == "tea 0"
      click(page, "link", "Main")
      assert text(page, "heading") == "tea 0"
      assert process(page) == process

      # The fields of the search have the values of the URL.
      assert value(page, "Text") == "tea"

      assert [value(page, "New"), value(page, "Small"), value(page, "Large")] == [
               true,
               false,
               true
             ]
    end

    test "loads a URL with a different document, and the process stops" do
      for {name, url, status} <- [{"Controls", "/controls", 200}, {"Plain", "/plain", 404}] do
        page = open(Site, "/finder")
        process = process(page)
        monitor = Process.monitor(process)
        click(page, "link", name)
        assert {url(page), status(page)} == {url, status}
        assert_receive {:DOWN, ^monitor, :process, ^process, :normal}
      end
    end

    test "sends a search for each change" do
      page = open(Site, "/finder?q=a&page=1")
      # The stream finds the process of the HTML.
      assert [_one] = :sys.get_state(page.tab).pages
      assert text(page, "paragraph") == "?q=a&page=1"
      fill(page, "Text", "b")
      assert url(page) == "/finder?q=b&more=&kind=a&page=1"
      assert text(page, "paragraph") == "?q=b&more=&kind=a&page=1"
      fill(page, "More", "c")
      fill(page, "Kind", "b")
      click(page, "checkbox", "New")
      click(page, "radio", "Small")
      assert url(page) == "/finder?q=b&more=c&kind=b&new=on&size=s&page=1"
      click(page, "button", "Go")
      assert url(page) == "/finder?q=b&more=c&kind=b&new=on&size=s&page=1&go=1"
      assert value(page, "Text") == "b"

      fill(page, "Other", "d")
      assert url(page) =~ "/finder?q=b"
      click(page, "button", "Find")
      assert url(page) == "/finder/form?other=d"
      assert title(page) == "form"
    end

    test "with no script, loads each URL, and a change sends nothing" do
      page = open(Site, "/finder", script: false)
      fill(page, "Text", "b")
      assert url(page) == "/finder"
      enter(page, "Text")
      assert url(page) == "/finder?q=b&more=&kind=a&page=1&go=1"
      click(page, "link", "Tea")
      assert title(page) == "tea"
    end

    test "gets a message of a channel, and a ping does nothing" do
      page = open(Site, "/finder")
      channel = Web.BroadcastChannel.new("finder")
      Web.BroadcastChannel.post_message(channel, :add)
      assert_has(page, "heading", "all 1")
      ref = :sys.get_state(page.tab).stream
      send(page.tab, {ref, :chunk, ": ping\n\n"})
      assert text(page, "heading") == "all 1"

      # A different change is not the end of the time.
      Process.send_after(page.tab, {ref, :chunk, ": ping\n\n"}, 20)
      wait = fn -> assert_has(page, "heading", "all 2", timeout: 100) end
      assert failure(wait) =~ ~s(heading "all 1")
    end
  end

  describe "a server with a fault:" do
    # The plug gets the other requests of the page.
    defp wrap(plug, step),
      do: open({Static, fn conn -> step.(conn) || plug.call(conn, plug.init([])) end}, "/")

    defp stream?(conn), do: Plug.Conn.get_req_header(conn, "accept") == ["text/event-stream"]

    test "a status for a form" do
      page = wrap(Controls, &if(&1.method == "POST", do: Plug.Conn.send_resp(&1, 403, "")))
      assert failure(fn -> click(page, "button", "Send") end) =~ "with the status 403"
      fill(page, "Text", "b")
      assert value(page, "Text") == "b"
    end

    test "no stream" do
      step = &if(stream?(&1), do: Plug.Conn.send_resp(&1, 406, ""))
      assert failure(fn -> wrap(Controls, step) end) =~ "got the status 406"
      step = &if(stream?(&1), do: Plug.Conn.send_chunked(&1, 200))
      assert failure(fn -> wrap(Controls, step) end) =~ "before its first event"
    end

    test "an end in the middle of the HTML" do
      step = fn conn ->
        Plug.Conn.chunk(Plug.Conn.send_chunked(conn, 200), "<p>")
        raise ArgumentError, "middle"
      end

      assert_raise ArgumentError, "middle", fn -> wrap(Controls, step) end
    end

    test "a page that never waits" do
      page = open(Controls, "/")
      :sys.replace_state(page.tab, &%{&1 | id: "other", timeout: 10})
      assert failure(fn -> url(page) end) =~ "does not end its work"
    end

    test "a change that removes an element before the action" do
      page = open(Controls, "/")
      assert {:error, text} = Tab.run(page.tab, {:click, 0})
      assert text =~ "removed this element"
    end

    test "a change goes to its place, or has a clear text" do
      html =
        "<p><?start name=\"1\">a<?start name=\"2\">b<?end>c<?end></p><p><?marker name=\"3\"></p><p>x<?start name=\"4\">y</p>"

      new = for id <- [1, 3, 4], do: ~s(<template for="#{id}">#{id}</template>)

      assert for(text <- all(static("#{html}#{new}"), "paragraph"), do: text.text) == [
               "1",
               "3",
               "x4"
             ]

      assert failure(fn -> static(~s(<p></p><template for="1">a</template>)) end) =~
               ~s(no place "1")
    end
  end

  defp process(page), do: :sys.get_state(page.tab).page

  describe "the faults of the code" do
    test "of a plug are in the test, with their place" do
      assert_raise ArgumentError, "a", fn -> static(fn _conn -> raise ArgumentError, "a" end) end
      assert catch_throw(static(fn _conn -> throw(:a) end)) == :a

      defmodule Router do
        use Plug.Router
        plug :match
        plug :dispatch
        get "/", do: raise(ArgumentError, "b #{conn.status}")
      end

      assert_raise ArgumentError, "b ", fn -> open(Router, "/") end
    end

    test "of a page are in the test, with their place" do
      page = open(Controls, "/")

      click = fn -> click(page, "button", "Fault") end
      assert {Controls, :submit, 2, _place} = place(click)
      assert_raise RuntimeError, fn -> text(page, "status") end
    end

    test "of a later value are in the test, with their place" do
      reject = fn _value -> raise "late" end
      state = fn [a] -> %{a: Web.Promise.then(a, reject)} end

      # The fault comes before the end of the first HTML, or after it.
      init = fn -> state.([Web.Promise.resolve(1)]) end
      wait = fn page -> assert_has(page, "listitem", nil, text: "never") end
      assert {__MODULE__, _function, 1, _place} = place(fn -> init |> late() |> wait.() end)

      page = late(Late.init(1, self(), state))
      assert text(page, "listitem") == "wait"
      assert_received {:resolve, [resolve]}
      resolve.(1)
      assert {__MODULE__, _function, 1, _place} = place(fn -> wait.(page) end)
      assert {__MODULE__, _function, 1, _place} = place(fn -> url(page) end)
    end

    test "that stop the process of the page are in the test" do
      test = self()

      page =
        late(fn ->
          send(test, {:page, self()})
          %{}
        end)

      assert_received {:page, process}
      refute_received {:page, _process}
      Process.exit(process, :kill)
      assert catch_exit(assert_has(page, "listitem")) == :killed
    end
  end

  # The place of the exception in an action.
  defp place(action) do
    action.()
  rescue
    RuntimeError -> List.first(__STACKTRACE__)
  end

  # The page `ARIA.Test.Late` with this state.
  defp late(init, options \\ []),
    do: open(Late, "/", [conn: Plug.Conn.assign(%Plug.Conn{}, :init, init)] ++ options)

  defp redirect(conn, status, url),
    do: conn |> Plug.Conn.put_resp_header("location", url) |> Plug.Conn.send_resp(status, "")
end
