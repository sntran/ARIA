defmodule Board.BrowserTest do
  # The board in a browser. The pages `a` and `b` are two open pages of Ann.
  use ARIA.Test.BrowserCase

  alias Board.Tickets

  setup do
    for %{id: id} <- Tickets.all(), do: act(%{"action" => "delete", "id" => id})
    %{url: url} = serve(Board)
    a = open(url)
    # The form of the name loads the page.
    eval(a, "(window.old = 1)")
    fill(a, "#user", "Ann")
    click(a, "header button")
    soon(a, "!window.old && $('header li')?.title === 'Ann'")
    connected(a)
    eval(a, "(window.same = 1)")
    %{a: a, b: open(url)}
  end

  defp act(action), do: Tickets.run(Map.put(action, "by", "Ann"))

  # The title of the first card in a column.
  defp first(column, title),
    do: "($('##{column} li a')?.innerText ?? '') === '#{title}'"

  # The page did not load again, and no error came.
  defp stays(page) do
    assert eval(page, "window.same") == 1
    assert errors(page) == []
  end

  test "a new ticket, its menu, and its drag", %{a: a, b: b} do
    fill(a, "#title", "New")
    click(a, {"button", "Add"})
    soon(b, first("todo", "New"))
    soon(a, "$('#title').value === ''")

    click(a, {"button", "Move New"})
    soon(a, "$$(':popover-open').length === 1")
    click(a, "#todo li button[name=move]")
    soon(b, first("doing", "New"))
    # The card is at a different place: it keeps the focus.
    soon(a, "document.activeElement.closest('#doing li') && !$(':popover-open')")

    # The mouse of WebDriver starts no drag.
    eval(a, """
    ["dragstart", "drop"].map((type, index, types) => {
      types.transfer ??= new DataTransfer();
      const event = { dataTransfer: types.transfer, bubbles: true, cancelable: true };
      return $(["#doing li", "#done"][index]).dispatchEvent(new DragEvent(type, event));
    })
    """)

    soon(b, first("done", "New"))
    stays(a)
  end

  test "a ticket: the search, the editor, a comment, and the delete", %{a: a, b: b} do
    for title <- ["New", "Old"], do: act(%{"action" => "add", "title" => title})
    soon(a, "$$('main li a').length === 2")
    fill(a, "[name=q]", "new")
    soon(a, "$$('main li a').length === 1 && location.search === '?q=new'")
    click(a, {"link", "New"})
    soon(a, "$('h1').innerText === 'New' && document.title === 'New - Board'")

    click(a, {"button", "Edit"})
    soon(a, "document.activeElement.name === 'title'")
    fill(a, "[name=text]", "One and two")
    fill(a, "[name=comment]", "Hello")
    click(a, {"button", "Send"})
    soon(a, "$('[role=log]').innerText.includes('Hello')")
    assert eval(a, "$('[name=text]').value") == "One and two"
    click(a, {"button", "Save"})
    soon(a, "$('article p.whitespace-pre-wrap')?.textContent === 'One and two'")
    assert eval(a, "document.activeElement.name") == "edit"

    click(a, {"button", "Delete"})
    soon(a, "$('#delete').matches(':modal')")
    assert eval(a, "document.activeElement.innerText") == "Keep"
    click(a, "dialog [name=delete]")
    soon(b, "$$('main li a').length === 1")
    stays(a)
  end
end
