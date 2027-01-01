defmodule Board.TicketPage do
  @moduledoc "One ticket, with its comments. Only one person can edit it at the same time."

  use ARIA.Live

  alias Board.Layout
  alias Board.People
  alias Board.Ticket
  alias Board.Tickets

  @impl ARIA.Live
  def init(%{request: request, params: %{"id" => id}}) do
    state = %{
      id: id,
      user: Board.Session.user(request),
      form: nil,
      # A form with no script (POST) must give the state of the URL again: it does not count.
      counts: request.method == "GET",
      sent: 0,
      note: nil
    }

    enter(state, :ticket)
    state
  end

  @impl ARIA.Live
  def channels(state), do: ["ticket-#{state.id}", "people", "board"]

  @impl ARIA.Live
  def submit(_fields, %{user: nil} = state), do: %{state | note: "Write your name first."}

  # The place tells the other people who edits the ticket. The process of the page has the
  # place: when the browser goes away, the next person can edit.
  def submit(%{"edit" => _}, state) do
    case {Tickets.get(state.id), enter(state, :edit)} do
      {nil, _place} -> state
      {_ticket, {:taken, name}} -> %{state | note: "#{name} edits this ticket now."}
      {ticket, :ok} -> %{state | form: Map.take(ticket, [:version, :title, :text]), note: nil}
    end
  end

  def submit(%{"cancel" => _}, state), do: close(state)

  # After a lost connection, or with no script, the place can go to the next person. The
  # version then finds the change of that person.
  def submit(%{"save" => version, "title" => title, "text" => text}, state)
      when is_binary(version) do
    action = %{"action" => "edit", "version" => number(version), "title" => title, "text" => text}

    case run(state, action) do
      {:ok, _ticket} ->
        close(state)

      {:error, error} ->
        version = (Tickets.get(state.id) || %{version: 0}).version
        %{state | form: %{version: version, title: title, text: text}, note: error}
    end
  end

  def submit(%{"comment" => text}, state) do
    case run(state, %{"action" => "comment", "text" => text}) do
      {:ok, _ticket} -> sent(%{state | note: nil})
      {:error, error} -> %{state | note: error}
    end
  end

  def submit(%{"delete" => _}, state) do
    run(state, %{"action" => "delete"})
    state
  end

  # A user can send each field, also one that the page does not have.
  def submit(_fields, state), do: state

  # A new `id` after each comment makes a new form, thus the input is empty.
  defp sent(%{counts: true} = state), do: %{state | sent: state.sent + 1}
  defp sent(state), do: state

  defp run(state, action),
    do: Tickets.run(Map.merge(action, %{"id" => state.id, "by" => state.user}))

  defp close(state) do
    enter(state, :ticket)
    %{state | form: nil, note: nil}
  end

  defp enter(state, place), do: People.enter(state.user, {place, state.id})

  defp number(text) do
    case Integer.parse(text) do
      {number, ""} -> number
      _other -> nil
    end
  end

  @impl ARIA.Live
  def document(state, page) do
    ticket = Tickets.get(state.id)
    Layout.document(if(ticket, do: ticket.title, else: "Not found") <> " - Board", page)
  end

  @impl ARIA.Live
  def render(state) do
    ticket = Tickets.get(state.id)

    ~HTML"""
    {{Layout.header(state.user, People.here())}}
    <main class="mx-auto max-w-2xl space-y-6 p-6">
      <a href="/" class="text-sm underline">All tickets</a>
      {{Layout.note(state.note)}}
      <%= if ticket do %>
        <%= if state.form do %>{{edit_form(state.form)}}<% else %>{{text(ticket, state)}}<% end %>
        {{comments(ticket.comments, state.sent)}}
      <% else %>
        <h1 class="text-2xl font-semibold">This ticket does not exist.</h1>
      <% end %>
    </main>
    """
  end

  defp text(ticket, state) do
    readers = People.at({:ticket, state.id}) -- [state.user || "Guest"]

    ~HTML"""
    <article id="ticket" class="space-y-4">
      <p class="text-sm text-stone-500 dark:text-stone-400">{{Ticket.column(ticket.column)}}, by {{ticket.by}}</p>
      <h1 class="text-2xl font-semibold wrap-anywhere">{{ticket.title}}</h1>
      <p class="whitespace-pre-wrap wrap-anywhere">{{ticket.text}}</p>
      <form method="post" class="flex flex-wrap items-center gap-2 text-sm">
        <button name="edit" value="1" class="{{Layout.button()}}">Edit</button>
        <button type="button" command="show-modal" commandfor="delete" class="{{Layout.button()}}">Delete</button>
        <dialog id="delete" aria-labelledby="delete-title" class="m-auto space-y-4 rounded-xl bg-white p-5 text-stone-900 shadow-xl backdrop:bg-stone-950/40 dark:bg-stone-800 dark:text-stone-100">
          <h2 id="delete-title" class="font-semibold">Delete this ticket and its comments?</h2>
          <button name="delete" value="1" class="{{Layout.main_button()}}">Delete</button>
          <button type="button" command="close" commandfor="delete" autofocus class="{{Layout.button()}}">Keep</button>
        </dialog>
        <span role="status" class="text-stone-500 dark:text-stone-400">{{for name <- People.at({:edit, state.id}), do: "#{name} edits this ticket now. "}}{{if readers != [], do: "Also here: #{Enum.join(readers, ", ")}."}}</span>
      </form>
    </article>
    """
  end

  defp edit_form(form) do
    ~HTML"""
    <form id="ticket" method="post" aria-label="Edit the ticket" class="space-y-3">
      <input name="title" value="{{initial(form.title)}}" aria-label="Title" required maxlength="120" class="{{Layout.input()}} w-full text-lg font-semibold">
      <textarea name="text" rows="8" aria-label="Text" maxlength="4000" class="{{Layout.input()}} block w-full">{{initial(form.text)}}</textarea>
      <button name="save" value="{{form.version}}" class="{{Layout.main_button()}}">Save</button>
      <button name="cancel" value="1" formnovalidate class="{{Layout.button()}}">Cancel</button>
    </form>
    """
  end

  defp comments(comments, sent) do
    ~HTML"""
    <section aria-labelledby="comments" class="space-y-3 border-t border-stone-200 pt-6 dark:border-stone-800">
      <h2 id="comments" class="font-semibold">Comments</h2>
      <ol role="log" aria-labelledby="comments" class="space-y-3">
        {{for {comment, number} <- Enum.with_index(comments, 1), do: comment(comment, number)}}
      </ol>
      <form id="comment-form-{{sent}}" method="post" class="flex gap-2 text-sm">
        <input id="new-comment" name="comment" aria-label="New comment" required maxlength="4000" class="{{Layout.input()}} grow">
        <button class="{{Layout.main_button()}}">Send</button>
      </form>
    </section>
    """
  end

  defp comment(comment, number) do
    ~HTML"""
    <li id="comment-{{number}}" class="rounded-lg bg-white p-3 ring-1 ring-stone-900/10 dark:bg-stone-800 dark:ring-white/10">
      <p class="text-xs text-stone-500 dark:text-stone-400">{{comment.by}}, {{Layout.time(comment.at)}}</p>
      <p class="whitespace-pre-wrap wrap-anywhere">{{comment.text}}</p>
    </li>
    """
  end
end
