defmodule ARIA.Test.Counter do
  @moduledoc false
  # A page for the tests. An agent has the data, and the number of the messages that the
  # page took. The content of the page shows the state and the data, and `submit/2` can
  # fail before or after its work.
  use ARIA.Live

  def start_link(channel), do: Agent.start_link(fn -> {channel, 0, 0} end, name: __MODULE__)
  def child_spec(channel), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [channel]}}
  def reset(channel), do: Agent.update(__MODULE__, fn _state -> {channel, 0, 0} end)
  def data, do: Agent.get(__MODULE__, &elem(&1, 1))
  def messages, do: Agent.get(__MODULE__, &elem(&1, 2))

  def write do
    channel =
      Agent.get_and_update(__MODULE__, fn {name, data, messages} ->
        {name, {name, data + 1, messages}}
      end)

    channel = Web.BroadcastChannel.new(channel)
    Web.BroadcastChannel.post_message(channel, :changed)
    Web.BroadcastChannel.close(channel)
  end

  @impl ARIA.Live
  def init(%{params: params}), do: params["url"] || "0"

  @impl ARIA.Live
  def channels(_url), do: [Agent.get(__MODULE__, &elem(&1, 0))]

  @impl ARIA.Live
  def submit(%{"click" => fault}, url) do
    if fault == "before", do: raise("a fault before the work")
    write()
    if fault == "after", do: raise("a fault after the work")
    url
  end

  @impl ARIA.Live
  def message(:changed, url) do
    Agent.update(__MODULE__, fn {name, data, messages} -> {name, data, messages + 1} end)
    url
  end

  @impl ARIA.Live
  def render(url), do: ~HTML|{{url}} {{data()}}|

  @impl ARIA.Live
  def document(url, page),
    do: ~HTML|<head><title>Page {{url}}</title></head><body>{{page}}</body>|
end

defmodule ARIA.Test.Patch do
  @moduledoc false
  # The steps of the browser for a `<template for>`, on the text of a page. The tests use
  # it as the reference for the changes.

  def apply(html, changes) do
    ~r/<template for="(.*?)">(.*?)<\/template>/s
    |> Regex.scan(IO.iodata_to_binary(changes))
    |> Enum.reduce(html, fn [_all, name, new], html ->
      marker = ~r/<\?(start|marker) name="#{Regex.escape(name)}">/
      [before, first, rest] = Regex.split(marker, html, include_captures: true, parts: 2)
      before <> new <> after_end(rest, if(first =~ "marker", do: 0, else: 1))
    end)
  end

  defp after_end(html, 0), do: html

  defp after_end(html, level) do
    [_before, marker, rest] =
      Regex.split(~r/<\?(start .*?|end)>/, html, include_captures: true, parts: 2)

    after_end(rest, if(marker == "<?end>", do: level - 1, else: level + 1))
  end
end

defmodule ARIA.Test.Echo do
  @moduledoc false
  # A page with a different document. Its state has all that the callbacks get.
  use ARIA.Live

  @impl ARIA.Live
  def init(%{url: url, params: params, assigns: assigns}),
    do: %{
      url: Web.URL.href(url),
      params: params,
      user: assigns[:user],
      channels: List.wrap(params["id"]),
      log: []
    }

  @impl ARIA.Live
  def channels(state), do: state.channels

  @impl ARIA.Live
  def submit(%{"file" => file}, state) do
    # A page can read a file more than one time.
    [text, text] = for _read <- 1..2, do: Web.await(Web.Blob.text(file))
    log(state, {file.name, text})
  end

  def submit(%{"leave" => _}, state), do: %{state | channels: ["other"]}
  def submit(%{"same" => _}, state), do: state
  def submit(fields, state), do: log(state, fields)

  @impl ARIA.Live
  def message(data, state), do: log(state, {:message, data})

  defp log(state, item), do: %{state | log: state.log ++ [item]}

  @impl ARIA.Live
  def render(state), do: ~HTML|<pre>{{inspect(state, limit: :infinity)}}</pre>|

  @impl ARIA.Live
  def document(_state, page), do: ~HTML|<!doctype html><title>Echo</title>{{page}}|
end

defmodule ARIA.Test.Text do
  @moduledoc false
  # A page with no form, and with no channel.
  use ARIA.Live

  @impl ARIA.Live
  def init(_context), do: nil

  # A page can use the names of the internal functions.
  def place(context), do: init(context)

  @impl ARIA.Live
  def render(nil), do: ~HTML|text|

  @impl ARIA.Live
  def document(nil, page), do: ~HTML|<!doctype html><title>Text</title>{{page}}|
end

defmodule ARIA.Test.Rows do
  @moduledoc false
  # A page with a long list. A form changes one row, or all of them.
  use ARIA.Live

  @impl ARIA.Live
  def init(_context), do: %{all: 0, one: 0}

  @impl ARIA.Live
  def submit(%{"all" => _}, state), do: %{state | all: state.all + 1}
  def submit(%{"one" => _}, state), do: %{state | one: state.one + 1}

  @impl ARIA.Live
  def render(state) do
    ~HTML|<ol>{{for id <- 1..300, do: row(id, state)}}</ol>|
  end

  defp row(id, state) do
    ~HTML|<li id="row-{{id}}">{{"Row #{id}"}}, {{if id == 7, do: state.one, else: state.all}}</li>|
  end

  @impl ARIA.Live
  def document(_state, page), do: ~HTML|<!doctype html><title>Rows</title>{{page}}|
end

defmodule ARIA.Test.Visit do
  @moduledoc false
  # A page that tells the test each call of `init/1` and `render/1`, and the process that
  # runs it.
  use ARIA.Live

  @impl ARIA.Live
  def init(%{params: %{"test" => test, "fault" => "init"}}) do
    send(test, {:init, self()})
    raise "a fault in init/1"
  end

  def init(%{params: %{"test" => test} = params}) do
    send(test, {:init, self()})
    %{test: test, fault: params["fault"], count: 0, callers: Process.get(:"$callers")}
  end

  @impl ARIA.Live
  def submit(%{"same" => _}, state), do: state
  def submit(%{"reset" => "same"}, state), do: {:reset, state}
  def submit(%{"reset" => _}, state), do: {:reset, %{state | count: state.count + 1}}
  def submit(_fields, state), do: %{state | count: state.count + 1}

  @impl ARIA.Live
  def render(%{fault: "render"}), do: throw(:render)

  def render(state) do
    send(state.test, {:render, self()})
    ~HTML|{{state.count}}|
  end

  @impl ARIA.Live
  def document(%{fault: "document", count: 1}, page),
    do: ~HTML|<!doctype html><title>Other</title>{{page}}|

  def document(_state, page), do: ~HTML|<!doctype html><title>Visit</title>{{page}}|
end

defmodule ARIA.Test.Late do
  @moduledoc false
  # A page whose values come later. Its request has the functions that give the promises, and
  # that can change the state after a form.
  use ARIA.Live

  alias Web.Promise

  @doc """
  The `init` of a state with promises. The page has the promises, thus they stop with it.
  `state` is a function of their list. The process `test` gets the functions that end them.
  """
  def init(count, test, state) do
    fn ->
      {promises, resolve} =
        Enum.unzip(for _ <- 1..count, do: Promise.with_resolvers() |> Tuple.delete_at(2))

      send(test, {:resolve, resolve})
      state.(promises)
    end
  end

  @impl ARIA.Live
  def init(%{assigns: assigns}), do: assigns[:init].()

  @impl ARIA.Live
  def submit(%{"set" => value}, state), do: Map.put(state, :set, value)

  def submit(%{"later" => value}, state),
    do: Map.put(state, :set, Promise.then(Promise.resolve(value), &String.upcase/1))

  @impl ARIA.Live
  def render(state), do: ~HTML|<ul>{{for {key, value} <- list(state), do: item(key, value)}}</ul>|

  defp list(state) when is_map(state) and not is_struct(state), do: Enum.sort(state)
  defp list(state), do: [all: state]

  defp item(key, %Promise{}), do: ~HTML|<li id="{{key}}">wait</li>|
  defp item(key, value), do: ~HTML|<li id="{{key}}">{{value}}</li>|

  @impl ARIA.Live
  def document(_state, page), do: ~HTML|<html lang="en"><body>{{page}}<footer>End</footer></body>|
end
