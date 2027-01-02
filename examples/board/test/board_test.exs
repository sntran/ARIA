defmodule BoardTest do
  # The tests use the board as a browser does: with `fetch`, over HTTP.
  use ExUnit.Case
  use Web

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

  defp get(path, headers \\ %{}), do: await(fetch(@url <> path, headers: headers))

  defp post(path, fields, cookie, headers \\ %{}) do
    form = Enum.reduce(fields, FormData.new(), fn {k, v}, form -> FormData.append(form, k, v) end)
    headers = Map.merge(%{"cookie" => cookie}, headers)
    await(fetch(@url <> path, method: "POST", body: form, headers: headers, redirect: "manual"))
  end

  defp text(response), do: await(Response.text(response))
  defp note(html), do: Regex.run(~r{<output[^>]*>(?:<\?start[^>]*>)?([^<]*)}, html) |> List.last()

  defp user(name) do
    response = post("/session", %{"user" => name}, "")
    assert {response.status, Headers.get(response.headers, "location")} == {303, "/"}
    response.headers |> Headers.get("set-cookie") |> String.split(";") |> hd()
  end

  # An open page: its stream of events, as the script of the page reads it.
  defp open(path, cookie) do
    controller = AbortController.new()
    headers = %{"accept" => "text/event-stream", "cookie" => cookie}
    response = await(fetch(@url <> path, headers: headers, signal: controller.signal))
    reader = ReadableStream.get_reader(response.body)
    [_all, name] = Regex.run(~r{id: (.*?)/.*\nevent: page}, until(reader, "event: url"))

    close = fn ->
      AbortController.abort(controller)
      get(path <> "?aria-closed=" <> name).status
    end

    %{reader: reader, name: name, close: close}
  end

  defp until(reader, text, read \\ "") do
    if read =~ text do
      read
    else
      %{value: value, done: false} = await(ReadableStreamDefaultReader.read(reader))
      until(reader, text, read <> to_string(value))
    end
  end

  defp nobody(place), do: if(People.at(place) != [], do: nobody(place))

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

  test "a person adds, moves, edits, and deletes a ticket, with no script" do
    ann = user("Ann")
    assert post("/", %{"title" => "<b>One</b>"}, ann).status == 303
    html = text(get("/", %{"cookie" => ann}))
    assert html =~ "&#60;b&#62;One&#60;/b&#62;"
    assert [%{id: id, by: "Ann", column: "todo"}] = Tickets.all()

    assert post("/", %{"move" => "#{id} done"}, ann).status == 303
    assert {0, []} = Tickets.column("todo", "", 20)
    assert {1, [%{id: ^id}]} = Tickets.column("done", "ONE", 20)
    assert {0, []} = Tickets.column("done", "two", 20)

    path = "/tickets/#{id}"
    assert text(post(path, %{"edit" => "1"}, ann)) =~ ~s(<button name="save" value="1")
    fields = %{"save" => "1", "title" => "Two", "text" => "Text"}
    assert post(path, fields, ann).status == 303
    assert post(path, %{"comment" => "Good"}, ann).status == 303
    assert %{title: "Two", text: "Text", comments: [%{by: "Ann", text: "Good"}]} = Tickets.get(id)

    # A person with the old page does not remove the work of a different person.
    html = text(post(path, %{fields | "text" => "Other"}, user("Ben")))
    assert note(html) == "A different person edited this ticket."
    assert html =~ "Other" and Tickets.get(id).text == "Text"

    post(path, %{"delete" => "1"}, ann)
    assert text(get(path)) =~ "This ticket does not exist."
  end

  test "only a signature of this server gives a name" do
    assert note(text(post("/", %{"title" => "One"}, ""))) == "Write your name first."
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
        do: assert(note(text(post("/", %{"title" => "One"}, cookie))) == "Write your name first.")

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
    ann = open("/tickets/#{id}", user("Ann"))
    ben = open("/tickets/#{id}", user("Ben"))
    assert Enum.sort(People.at({:ticket, "#{id}"})) == ["Ann", "Ben"]

    assert post("/tickets/#{id}", %{"edit" => "1"}, "", %{"aria-live" => ann.name}).status == 204
    until(ben.reader, "Ann edits this ticket now.")
    assert post("/tickets/#{id}", %{"edit" => "1"}, "", %{"aria-live" => ben.name}).status == 204
    until(ben.reader, "Ann edits this ticket now.")
    assert People.at({:edit, "#{id}"}) == ["Ann"]

    act(%{"action" => "comment", "id" => id, "text" => "Good"})
    until(ann.reader, "Good")

    # A person who closes the page goes out of the list at once, and the next one can edit.
    assert ann.close.() == 204
    nobody({:edit, "#{id}"})
    assert post("/tickets/#{id}", %{"edit" => "1"}, "", %{"aria-live" => ben.name}).status == 204
    assert People.at({:edit, "#{id}"}) == ["Ben"]
    assert ben.close.() == 204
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
