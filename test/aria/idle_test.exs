defmodule ARIA.IdleTest do
  # After 5 seconds with no event, the two processes of a page hibernate: the one of the page,
  # and the one of its connection. These tests wait for that time, thus they run while the
  # other tests run.
  use ExUnit.Case, async: true

  import ARIA.Test.Poll

  alias ARIA.Live
  alias ARIA.Live.Page
  alias ARIA.Test.Visit
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultReader

  # `:erlang.hibernate/0` keeps the stack, thus the function of the connection is `pull/2`. All
  # other waits of `pull/2` are in a function of `:gen_server`.
  defp hibernates?(pid) do
    Process.info(pid, :current_function) in [
      {:current_function, {:gen_server, :loop_hibernate, 4}},
      {:current_function, {Page, :pull, 2}}
    ]
  end

  test "the processes of a page with no events hibernate, and then take the next event" do
    test = self()

    fetch = fn query, init ->
      request = Web.Request.new("http://localhost/" <> query, init)
      Live.fetch(Visit, request, %{"test" => test})
    end

    html = Web.await(Web.Response.text(fetch.("", [])))
    [_, id] = Regex.run(~r{page="([\w-]+/[\d.]+)"}, html)
    accept = %{"accept" => "text/event-stream"}
    reader = ReadableStream.get_reader(fetch.("?aria-page=#{id}", headers: accept).body)
    read = fn -> ReadableStreamDefaultReader.read(reader) end
    [_, name] = Regex.run(~r{id: ([\w-]+)}, Web.await(read.()).value)
    next = read.()

    [page] = :pg.get_members(Page, name)
    until(fn -> :sys.get_state(page).pull end)
    {connection, _tag} = :sys.get_state(page).pull
    refute hibernates?(connection)
    until(fn -> hibernates?(page) and hibernates?(connection) end, 10_000)

    form = [method: "POST", body: "add=1", headers: %{"aria-live" => name}]
    content = %{"content-type" => "application/x-www-form-urlencoded"}
    form = Keyword.update!(form, :headers, &Map.merge(&1, content))
    assert fetch.("", form).status == 204
    assert Web.await(next).value =~ ~s(<?start name="1">1<?end>)
  end
end
