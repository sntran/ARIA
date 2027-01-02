defmodule ARIA.TLA.FirstPageConformanceTest do
  # Compares the first HTML of a real page with the specification `tla/FirstPage.tla`.
  #
  # The test is the browser. It gives the values of the page, reads the HTML and the events,
  # and does each command on the real process and on the specification.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ARIA.Live.Page
  alias ARIA.Test.Late
  alias ARIA.Test.Patch
  alias ARIA.Test.Poll
  alias ARIA.Test.SpecModel
  alias Web.ReadableStream
  alias Web.ReadableStreamDefaultReader

  @values 4
  @limits [{"Values = 2", "Values = #{@values}"}, {"MaxCuts = 1", "MaxCuts = 2"}]

  @tag timeout: 120_000
  property "a page sends its first HTML and its events as the specification permits" do
    command =
      frequency([{5, constant(:come)}, {5, constant(:read)}, {1, constant(:time)}] ++ rare())

    check all(commands <- list_of(command, max_length: 20), max_runs: 300) do
      run = load(%{model: SpecModel.start("FirstPage", @limits)})
      run = Enum.reduce(commands, compare(run), &compare(command(&1, &2)))

      # With the script, the browser shows all the values at the end.
      last = List.duplicate(:come, @values) ++ [:script | List.duplicate(:read, 2 * @values)]
      run = Enum.reduce(last, run, &compare(command(&1, &2)))
      run = Enum.reduce(last, run, &compare(command(&1, &2)))
      assert shown(run.html) == @values
      Process.exit(run.page, :kill)
    end
  end

  defp rare, do: for(command <- [:script, :cut], do: {1, constant(command)})

  # The first part of the HTML.
  defp load(run) do
    init =
      Late.init(
        @values,
        self(),
        &Map.new(Enum.with_index(&1), fn {value, key} -> {key, value} end)
      )

    request = Web.Request.new("http://localhost/late")
    assigns = %{init: init}
    context = %{request: request, url: Web.URL.new(request.url), params: %{}, assigns: assigns}

    {:html, html, {page, _ref} = stream} = Page.html(Late, context, nil)
    assert_received {:resolve, resolve}
    html = ReadableStream.get_reader(Page.html_stream(stream, html, false))

    loaded = %{
      page: page,
      resolve: resolve,
      reader: html,
      html: read(html),
      events: nil,
      says: nil
    }

    Map.merge(run, loaded)
  end

  # The values come in their sequence: the content of the page is their number.
  defp command(:come, %{resolve: [resolve | more]} = run) do
    resolve.("value")
    Poll.until(fn -> length(:sys.get_state(run.page).promises) == length(more) end)
    actions(%{run | resolve: more}, ["Come"])
  end

  # The browser reads the next part of the HTML, if there is one.
  defp command(:read, %{reader: reader} = run) when reader != nil do
    cond do
      SpecModel.enabled?(run.model, "SendHtml") ->
        actions(%{run | html: run.html <> read(reader)}, ["SendHtml", "Parse"])

      SpecModel.enabled?(run.model, "EndHtml") ->
        actions(end_html(run), ["EndHtml", "Parse"])

      SpecModel.enabled?(run.model, "Parse") ->
        run |> end_html() |> actions(["Parse"]) |> ready()

      true ->
        run
    end
  end

  defp command(:read, %{events: events} = run) when events != nil do
    run = ready(run)

    if run.events && SpecModel.enabled?(run.model, "SendEvent"),
      do:
        run |> Map.update!(:html, &(&1 <> data(read(events)))) |> actions(["SendEvent", "Apply"]),
      else: run
  end

  # The values need too much time.
  defp command(:time, run) do
    if SpecModel.enabled?(run.model, "Timeout") do
      send(run.page, {:timeout, :sys.get_state(run.page).timer, :page})
      actions(run, ["Timeout"])
    else
      run
    end
  end

  defp command(:cut, %{reader: reader} = run) when reader != nil do
    if SpecModel.enabled?(run.model, "Cut") do
      Web.await(ReadableStreamDefaultReader.cancel(reader))

      names =
        if SpecModel.get(run.model, "proc") == "html", do: ["Cut", "StreamEnd"], else: ["Cut"]

      %{run | reader: nil} |> actions(names) |> ready()
    else
      run
    end
  end

  # The script sends the last version that the browser shows.
  defp command(:script, %{events: nil} = run) do
    response = Page.open(Late, %{}, version(run.html), nil, false)
    events = ReadableStream.get_reader(response.body)
    text = read(events)
    [_, id] = Regex.run(~r/^retry: \d+\nid: (\S+)\nevent: page\n/, text)
    run = %{run | events: events, says: hash(id)}
    # The first event can have a change after it. The script applies it later.
    run = actions(run, ["Script", "Connect"])
    assert SpecModel.enabled?(run.model, "SendEvent") == (text =~ "<template")

    if text =~ "<template",
      do: run |> Map.put(:first, data(text)) |> actions(["SendEvent"]) |> ready(),
      else: run |> Map.put(:first, nil) |> ready()
  end

  defp command(_none, run), do: run

  defp end_html(run) do
    assert read(run.reader) == "</body>"
    assert read(run.reader) == nil
    %{run | reader: nil}
  end

  # With all the HTML, the script applies the events, or loads the page again.
  defp ready(%{events: nil} = run), do: run

  defp ready(run) do
    same = hash(version(run.html)) == run.says

    cond do
      SpecModel.enabled?(run.model, "Ready") ->
        assert same
        run = actions(%{run | html: run.html <> (run.first || "")}, ["Ready"])
        run = if run.first, do: actions(run, ["Apply"]), else: run
        %{run | first: nil}

      SpecModel.enabled?(run.model, "Reload") ->
        refute same
        Process.exit(run.page, :kill)
        run |> actions(["Reload"]) |> load()

      true ->
        run
    end
  end

  defp compare(run) do
    model = SpecModel.to_map(run.model)
    page = :sys.get_state(run.page)
    assert @values - length(page.promises) == model["came"]
    assert {page.html, page.stream != nil} == {model["proc"] == "html", model["proc"] != "wait"}
    assert shown(run.html) == model["shown"]
    run
  end

  defp actions(run, names),
    do: %{run | model: Enum.reduce(names, run.model, &SpecModel.step!(&2, &1))}

  # The text of the browser has the changes at its end.
  defp shown(html) do
    [first | changes] = String.split(html, "<template for", parts: 2)
    html = Patch.apply(first, Enum.map(changes, &["<template for" | &1]))
    length(Regex.scan(~r/>value</, html))
  end

  defp version(html) do
    [[_all, id]] = Regex.scan(~r/<aria-live page="(.*?)">/, html) |> Enum.take(-1)
    id
  end

  defp hash(id), do: id |> String.split("/") |> List.last()

  defp data(text),
    do: for("data: <" <> line <- String.split(text, "\n"), into: "", do: "<" <> line)

  defp read(reader), do: Web.await(ReadableStreamDefaultReader.read(reader)).value
end
