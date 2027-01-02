defmodule BoardTest do
  # The tests of the pages do what a person does: see `ARIA.Test`. The other ones use HTTP.
  use ExUnit.Case
  use Web

  import ARIA.Test

  alias Board.People
  alias Board.Signature
  alias Board.Tickets

  @url "http://localhost:4002"

  setup do
    for %{id: id} <- Tickets.all(), do: act(%{"action" => "delete", "id" => id})
    :ok
  end

  defp act(action), do: Tickets.run(Map.put_new(action, "by", "Ann"))

  defp ticket(title) do
    {:ok, ticket} = act(%{"action" => "add", "title" => title})
    ticket
  end

  # The board of a person, after the form for the name.
  defp person(name, options \\ []) do
    page = open(Board, "/", options)
    fill(page, "Your name", name)
    click(page, "button", "Keep")
  end

  defp get(path), do: await(fetch(@url <> path))

  defp post(path, fields, cookie, headers \\ %{}) do
    form = Enum.reduce(fields, FormData.new(), fn {k, v}, form -> FormData.append(form, k, v) end)
    headers = Map.merge(%{"cookie" => cookie}, headers)
    await(fetch(@url <> path, method: "POST", body: form, headers: headers, redirect: "manual"))
  end

  defp note(response) do
    html = await(Response.text(response))
    Regex.run(~r{<output[^>]*>(?:<\?start[^>]*>)?([^<]*)}, html) |> List.last()
  end

  defp user(name) do
    response = post("/session", %{"user" => name}, "")
    assert {response.status, Headers.get(response.headers, "location")} == {303, "/"}
    response.headers |> Headers.get("set-cookie") |> String.split(";") |> hd()
  end

  defp import_file(name, text) do
    form = %{"file" => File.new([text], name)}
    assert post("/", form, user("Ann")).status == 303
    imported()
  end

  defp imported do
    case Board.Import.last() do
      %{status: :runs} -> imported()
      last -> {last.count, last.status}
    end
  end

  for script <- [true, false] do
    test "a person adds, moves, edits, and deletes a ticket, with script: #{script}" do
      page = person("Ann", script: unquote(script))
      fill(page, "Title of a new ticket", "<b>One</b>")
      click(page, "button", "Add")
      assert value(page, "Title of a new ticket") == ""
      assert page |> within("region", "To do 1") |> text("listitem") =~ "Ann, no comments"

      click(page, "button", "Move <b>One</b>")
      click(page, "button", "Move to Done")
      refute_has(page, "region", "To do 1")
      page |> within("region", "Done 1") |> click("link", "<b>One</b>")
      assert title(page) == "<b>One</b> - Board"

      click(page, "button", "Edit")
      fill(page, "Title", "Two")
      fill(page, "Text", "Text")
      click(page, "button", "Save")
      assert text(page, "heading", "Two") == "Two"

      fill(page, "New comment", "Good")
      enter(page, "New comment")
      assert text(page, "log", "Comments") =~ ~r/^Ann, .* Good$/
      assert [%{title: "Two", text: "Text", comments: [%{by: "Ann"}]}] = Tickets.all()

      click(page, "button", "Delete")

      page
      |> within("dialog", "Delete this ticket and its comments?")
      |> click("button", "Delete")

      assert text(page, "heading") == "This ticket does not exist."
    end
  end

  test "a person with the old page does not remove the work of a different person" do
    %{id: id} = ticket("One")
    save = %{"save" => "1", "title" => "Two", "text" => "Text"}
    assert post("/tickets/#{id}", save, user("Ann")).status == 303
    response = post("/tickets/#{id}", %{save | "text" => "Other"}, user("Ben"))
    assert note(response) == "A different person edited this ticket."
    assert Tickets.get(id).text == "Text"
  end

  test "a search, and a column with more cards" do
    for number <- 1..21, do: ticket("Ticket #{number}")
    page = person("Ann")
    todo = within(page, "region", ~r/^To do/)
    assert length(all(todo, "listitem")) == 20
    click(todo, "link", "Show more")
    assert length(all(todo, "listitem")) == 21
    fill(page, "Search the titles", "20")
    assert url(page) == "/?q=20"
    assert for(link <- all(todo, "link"), do: link.text) == ["Ticket 20"]
  end

  test "only a signature of this server gives a name" do
    assert note(post("/", %{"title" => "One"}, "")) == "Write your name first."
    [_name, value] = String.split(user("Ann"), "=", parts: 2)
    [_ann, signature] = String.split(value, ".")
    ben = Base.url_encode64("Ben", padding: false)

    for cookie <- [
          "board=#{ben}.#{signature}",
          "board=#{ben}",
          "board=.",
          "board=%%.%%",
          "board=a.b.c"
        ],
        do: assert(note(post("/", %{"title" => "One"}, cookie)) == "Write your name first.")

    assert Tickets.all() == []
    header = %{"sec-fetch-site" => "cross-site"}
    assert post("/session", %{"user" => "Ben"}, "", header).status == 403
    assert post("/", %{"title" => "One"}, user("Ann"), header).status == 403
  end

  test "each value that a user can send is no fault" do
    ticket = ticket("One")
    ann = user("Ann")
    file = File.new(["a"], "a.txt")

    for path <- ["/", "/tickets/#{ticket.id}", "/tickets/x", "/tickets/99999999999999999999"],
        name <- ~w(title move edit save comment cancel stop other),
        value <- ["", " ", "x", "1 x", "#{ticket.id} x", String.duplicate("é", 10_000), file],
        do: assert(post(path, %{name => value}, ann).status in [200, 303], "#{path} #{name}")

    assert get("/?q=%00%FF&all=x").status == 200
  end

  test "the people in the list, and only one person edits a ticket" do
    %{id: id} = ticket("One")
    [ann, ben] = for name <- ["Ann", "Ben"], do: click(person(name), "link", "One")
    assert_has(ann, "status", nil, text: "Also here: Ben.")
    people = all(within(ann, "list", "People who are here"), "listitem")
    assert for(person <- people, do: person.text) == ["Ann", "Ben"]

    click(ann, "button", "Edit")
    assert_has(ben, "status", nil, text: ~r/^Ann edits this ticket now/)
    click(ben, "button", "Edit")
    refute_has(ben, "form", "Edit the ticket")
    assert People.at({:edit, "#{id}"}) == ["Ann"]

    fill(ben, "New comment", "Good")
    click(ben, "button", "Send")
    assert_has(ann, "log", "Comments", text: ~r/Good/)

    # A person who leaves the page goes out of the list at once, and the next one can edit.
    click(ann, "link", "All tickets")
    refute_has(ben, "status", nil, text: ~r/^Ann edits/)
    click(ben, "button", "Edit")
    assert_has(ben, "form", "Edit the ticket")
    assert People.at({:edit, "#{id}"}) == ["Ben"]
  end

  test "a file of a person, and its result" do
    page = person("Ann")
    click(page, "button", "Import")
    fill(page, "File", File.new(["One\nTwo\n"], "a.txt"))
    click(page, "button", "Start")
    assert_has(page, "status", nil, text: "Import of 2 tickets: Done")
    assert_has(page, "link", "Two")
  end

  test "an export is a correct import" do
    {count, status} =
      import_file(
        "a.txt",
        "One\n\n  Two \n{\"title\":\"Three\",\"column\":\"done\"}\n{\"a\":1}\n"
      )

    assert {count, status} == {4, "Done"}
    titles = Tickets.all() |> Enum.map(&{&1.title, &1.column}) |> Enum.sort()
    assert titles == [{"One", "todo"}, {"Three", "done"}, {"Two", "todo"}, {"{\"a\":1}", "todo"}]

    file = await(Response.bytes(get("/api/export")))
    for %{id: id} <- Tickets.all(), do: act(%{"action" => "delete", "id" => id})
    assert import_file("board.jsonl.gz", file) == {4, "Done"}
    assert Tickets.all() |> Enum.map(&{&1.title, &1.column}) |> Enum.sort() == titles
  end

  test "a wrong file and a full board stop the import" do
    assert import_file("a.txt", String.duplicate("a", 100_000)) == {0, "A line is too long."}

    assert {0, text} = import_file("a.gz", "no gzip")
    assert text not in ["Done", "Stopped"]
    assert import_file("a.txt", String.duplicate("a\n", 10_050)) == {10_000, "The board is full."}
    assert post("/", %{"file" => File.new([""], "")}, user("Ann")).status == 200
  end

  test "a stop of the import keeps the tickets before it" do
    file = File.new([String.duplicate("a\n", 10_000)], "a.txt")
    # The table takes no lines until the stop: the import cannot come to its end before it.
    :ok = :sys.suspend(Tickets)
    assert Board.Import.start(file, "Ann") == :ok
    assert Board.Import.start(file, "Ben") == {:error, "A different import runs now."}
    assert post("/", %{"stop" => "1"}, user("Ann")).status == 303
    :ok = :sys.resume(Tickets)
    {count, status} = imported()
    assert status == "Stopped" and count < 10_000
    # The last rows can be in the table with no count.
    assert length(Tickets.all()) in [count, count + 100]
  end

  test "the API" do
    ticket = ticket("One")
    assert await(Response.json(get("/api/tickets/#{ticket.id}")))["title"] == "One"
    assert get("/api/tickets/x").status == 404
    assert get("/api/x").status == 404

    run = fn body, signature ->
      init = [method: "POST", body: body, headers: %{"x-signature" => signature}]
      response = await(fetch(@url <> "/api/actions", init))
      {response.status, await(Response.json(response))}
    end

    body =
      JSON.encode!(%{"action" => "move", "id" => ticket.id, "column" => "doing", "by" => "CI"})

    assert {401, _} = run.(body, "")
    # A signature of a cookie is not a signature of an action.
    assert {401, _} = run.(body, Signature.sign("session", body))

    assert {200, %{"ticket" => %{"column" => "doing"}}} =
             run.(body, Signature.sign("action", body))

    assert {400, _} = run.("[]", Signature.sign("action", "[]"))
    bad = JSON.encode!(%{"action" => "fly", "id" => ticket.id, "by" => "CI"})
    assert {422, %{"error" => _}} = run.(bad, Signature.sign("action", bad))
  end

  test "the events give all tickets, and then each change" do
    ticket("One")
    test = self()
    source = EventSource.new(@url <> "/api/events")
    EventSource.onmessage(source, &send(test, {:event, JSON.decode!(&1.data)}))
    assert_receive {:event, %{"all" => [%{"title" => "One"}]}}, 2_000
    %{id: id} = ticket("Two")
    assert_receive {:event, %{"tickets" => [%{"id" => ^id}], "news" => [%{"text" => news} | _]}}
    assert news == "Ann added “Two”"
    act(%{"action" => "delete", "id" => id})
    assert_receive {:event, %{"deleted" => [^id]}}
    EventSource.close(source)

    # A server with a leader puts the same events in its table.
    leader = %Board.Ticket{id: 7, title: "Leader", by: "Ben", at: 1}
    Tickets.put(%{"all" => [leader], "news" => []})
    assert Tickets.all() == [leader] and Tickets.column("todo", "", 20) == {1, [leader]}
  end
end
