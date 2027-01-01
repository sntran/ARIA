defmodule Board.Home do
  @moduledoc "The board: the columns, a search, an import, and the last changes."

  use ARIA.Live

  alias Board.Import
  alias Board.Layout
  alias Board.People
  alias Board.Ticket
  alias Board.Tickets
  alias Web.URL
  alias Web.URLSearchParams

  # A column shows more cards on request: `?all=todo`.
  @cards 20
  @all 1_000

  @impl ARIA.Live
  def init(%{request: request, url: url}) do
    user = Board.Session.user(request)
    People.enter(user, :board)
    search = URL.search_params(url)

    %{
      user: user,
      query: URLSearchParams.get(search, "q") || "",
      all: URLSearchParams.get(search, "all"),
      note: nil,
      # A form with no script (POST) must give the state of the URL again: it does not count.
      counts: request.method == "GET",
      added: 0
    }
  end

  @impl ARIA.Live
  def channels(_state), do: ["board", "people", "import"]

  @impl ARIA.Live
  def submit(_fields, %{user: nil} = state), do: %{state | note: "Write your name first."}

  def submit(%{"title" => title}, state) do
    state = run(state, %{"action" => "add", "title" => title})
    if state.counts and state.note == nil, do: %{state | added: state.added + 1}, else: state
  end

  def submit(%{"move" => move}, state) when is_binary(move) do
    [id | column] = String.split(move, " ", parts: 2)
    run(state, %{"action" => "move", "id" => id, "column" => List.first(column)})
  end

  def submit(%{"file" => %Web.File{name: name} = file}, state) when name != "",
    do: note(state, Import.start(file, state.user))

  def submit(%{"file" => _}, state), do: %{state | note: "Select a file first."}

  def submit(%{"stop" => _}, state) do
    Import.stop()
    state
  end

  # A user can send each field, also one that the page does not have.
  def submit(_fields, state), do: state

  defp run(state, action), do: note(state, Tickets.run(Map.put(action, "by", state.user)))

  # The change is in the log of the page: only an error needs a note.
  defp note(state, {:error, text}), do: %{state | note: text}
  defp note(state, _ok), do: %{state | note: nil}

  @impl ARIA.Live
  def document(_state, page), do: Layout.document("Board", page)

  @impl ARIA.Live
  def render(state) do
    ~HTML"""
    {{Layout.header(state.user, People.here())}}
    <main class="mx-auto grid max-w-7xl gap-6 p-6 lg:grid-cols-[1fr_16rem]">
      <h1 class="sr-only">Board</h1>
      <div class="flex flex-wrap items-center gap-3 text-sm lg:col-span-2">
        <search>
          <form>
            <input type="search" name="q" value="{{initial(state.query)}}" aria-label="Search the titles" placeholder="Search" class="{{Layout.input()}} w-64">
          </form>
        </search>
        {{Layout.note(state.note)}}
        <div class="ml-auto flex items-center gap-2">
          {{import_form(Import.last())}}
          <a href="/api/export" download class="{{Layout.button()}}">Export</a>
        </div>
      </div>
      <form id="move" method="post" hidden></form>
      <div class="grid items-start gap-4 md:grid-cols-3">
        {{for {id, name} <- Ticket.columns(), do: column(id, name, state)}}
      </div>
      <aside class="text-sm">
        <section aria-labelledby="news">
          <h2 id="news" class="mb-2 font-semibold">Last changes</h2>
          <ol role="log" aria-labelledby="news" class="space-y-2 text-stone-600 dark:text-stone-400">
            {{for news <- Tickets.news(), do: news(news)}}
          </ol>
        </section>
      </aside>
    </main>
    """
  end

  defp column(id, name, state) do
    limit = if state.all == id, do: @all, else: @cards
    {count, tickets} = Tickets.column(id, state.query, limit)

    ~HTML"""
    <section id="{{id}}" data-column="{{id}}" aria-labelledby="{{id}}-name" class="rounded-xl bg-stone-200/60 p-3 dark:bg-stone-900">
      <h2 id="{{id}}-name" class="mb-3 flex items-center gap-2 px-1 text-sm font-semibold">
        {{name}} <span class="rounded-full bg-stone-300/70 px-2 text-xs tabular-nums dark:bg-stone-800">{{count}}</span>
      </h2>
      <%= if id == "todo" do %>{{add_form(state.added)}}<% end %>
      <ol class="space-y-2">{{for ticket <- tickets, do: card(ticket)}}</ol>
      <%= if count > limit do %>
        <a href="/?{{URLSearchParams.to_string(URLSearchParams.new(%{q: state.query, all: id}))}}" class="mt-3 block rounded-md p-1 text-center text-sm underline">Show more</a>
      <% end %>
    </section>
    """
  end

  # A new `id` after each ticket makes a new form, thus the input is empty.
  defp add_form(added) do
    ~HTML"""
    <form id="add-{{added}}" method="post" class="mb-3 flex gap-2 text-sm">
      <input id="title" name="title" aria-label="Title of a new ticket" placeholder="New ticket" required maxlength="120" class="{{Layout.input()}} min-w-0 grow">
      <button class="{{Layout.main_button()}}">Add</button>
    </form>
    """
  end

  # A drag of the card, and the menu of the card, do the same.
  defp card(ticket) do
    ~HTML"""
    <li id="ticket-{{ticket.id}}" draggable="true" class="flex items-start gap-2 rounded-lg bg-white p-3 shadow-xs ring-1 ring-stone-900/10 dark:bg-stone-800 dark:ring-white/10">
      <div class="min-w-0 grow">
        <a href="/tickets/{{ticket.id}}" draggable="false" class="font-medium wrap-anywhere hover:underline">{{ticket.title}}</a>
        <p class="mt-1 text-xs text-stone-500 dark:text-stone-400">{{ticket.by}}, {{comments(length(ticket.comments))}}</p>
      </div>
      <button popovertarget="move-{{ticket.id}}" aria-label="Move {{ticket.title}}" class="rounded-md px-2 hover:bg-stone-100 focus-visible:outline-2 focus-visible:outline-teal-600 dark:hover:bg-stone-700">⋯</button>
      <div id="move-{{ticket.id}}" popover class="inset-auto m-0 rounded-lg bg-white p-1 text-sm text-stone-900 shadow-lg ring-1 ring-stone-900/10 [position-area:bottom_span-left] dark:bg-stone-800 dark:text-stone-100 dark:ring-white/10">
        {{for {column, name} <- Ticket.columns(), column != ticket.column, do: move(ticket.id, column, name)}}
      </div>
    </li>
    """
  end

  defp move(id, column, name) do
    ~HTML"""
    <button form="move" name="move" value="{{id}} {{column}}" class="block w-full rounded-md px-3 py-1.5 text-left hover:bg-stone-100 focus-visible:outline-2 focus-visible:outline-teal-600 dark:hover:bg-stone-700">Move to {{name}}</button>
    """
  end

  defp comments(0), do: "no comments"
  defp comments(1), do: "1 comment"
  defp comments(count), do: "#{count} comments"

  # Only one import runs at the same time: the form goes away while it runs.
  defp import_form(%{status: :runs} = last) do
    ~HTML"""
    <form id="import" method="post" class="flex items-center gap-2">
      <span role="status">{{last.by}} imports: <span class="tabular-nums">{{last.count}}</span> tickets</span>
      <button name="stop" value="1" class="{{Layout.button()}}">Stop</button>
    </form>
    """
  end

  defp import_form(last) do
    ~HTML"""
    <div id="import" class="flex items-center gap-2">
      <span role="status">{{if last, do: "Import of #{last.count} tickets: #{last.status}"}}</span>
      <button popovertarget="file" class="{{Layout.button()}}">Import</button>
      <form id="file" popover method="post" enctype="multipart/form-data" class="m-auto w-96 space-y-3 rounded-xl bg-white p-5 text-stone-900 shadow-xl ring-1 ring-stone-900/10 backdrop:bg-stone-950/40 dark:bg-stone-800 dark:text-stone-100">
        <h2 class="font-semibold">Import tickets</h2>
        <p>A text file with one title on each line, or a file of the export. A file with gzip is also good.</p>
        <input type="file" name="file" aria-label="File" accept=".txt,.jsonl,.gz" class="block w-full">
        <button class="{{Layout.main_button()}}">Start</button>
      </form>
    </div>
    """
  end

  defp news(%{"at" => at, "text" => text}) do
    ~HTML"""
    <li id="news-{{at}}">{{Layout.time(at)}} {{text}}</li>
    """
  end
end
