defmodule Board.Layout do
  @moduledoc "The document around each page, and the components of the pages."

  import ARIA.Template

  alias Board.Tickets

  @doc "The document."
  def document(title, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <meta name="color-scheme" content="light dark">
        <title>{{title}}</title>
        <link rel="icon" href="{{icon(Tickets.count("todo"))}}">
        <link rel="stylesheet" href="/assets/board.css">
        <script type="module" src="/assets/board.js"></script>
      </head>
      <body class="group min-h-dvh bg-stone-100 text-stone-900 dark:bg-stone-950 dark:text-stone-100">
        {{page}}
        <p role="status" class="fixed right-4 bottom-4 text-sm font-medium">
          <span class="{{notice()}} group-has-[button[aria-busy=true]]:block">Please wait.</span>
          <span class="{{notice()}} group-has-[aria-live[connecting]]:block">The connection is lost. The page connects again.</span>
        </p>
      </body>
    </html>
    """
  end

  # The number of the open tickets is in the icon of each tab.
  defp icon(count) do
    text = if count > 99, do: "99+", else: count

    svg =
      ~HTML"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">
        <rect width="32" height="32" rx="8" fill="teal"/>
        <text x="16" y="22" text-anchor="middle" font-family="sans-serif" font-size="16" fill="white">{{text}}</text>
      </svg>
      """

    "data:image/svg+xml," <> Web.encode_uri_component(svg |> to_iodata() |> IO.iodata_to_binary())
  end

  @doc "The top of a page: the name of the user, and the people who are here."
  def header(user, here) do
    ~HTML"""
    <header class="flex flex-wrap items-center gap-x-6 gap-y-3 border-b border-stone-200 px-6 py-3 dark:border-stone-800">
      <a href="/" class="text-lg font-semibold tracking-tight">Board</a>
      <ul aria-label="People who are here" class="flex -space-x-2">
        {{for {name, _places} <- here, do: person(name)}}
      </ul>
      <form method="post" action="/session" class="ml-auto flex items-center gap-2 text-sm">
        <label for="user">Your name</label>
        <input id="user" name="user" value="{{initial(user)}}" maxlength="30" autocomplete="nickname" class="{{input()}} w-36">
        <button class="{{button()}}">Keep</button>
      </form>
    </header>
    """
  end

  defp person(name) do
    ~HTML"""
    <li id="person-{{name}}" title="{{name}}" class="grid size-8 place-items-center rounded-full bg-teal-700 text-xs font-semibold text-white ring-2 ring-stone-100 dark:ring-stone-950">
      <span aria-hidden="true">{{name |> String.slice(0, 2) |> String.upcase()}}</span>
      <span class="sr-only">{{name}}</span>
    </li>
    """
  end

  @doc "The answer to an action, for the eyes and for a screen reader."
  def note(text) do
    ~HTML"""
    <output class="block min-h-6 text-sm font-medium text-amber-800 dark:text-amber-300">{{text}}</output>
    """
  end

  @doc "A time, in UTC."
  def time(at) do
    time = DateTime.from_unix!(at, :millisecond)

    ~HTML"""
    <time datetime="{{DateTime.to_iso8601(time)}}" class="tabular-nums">{{Calendar.strftime(time, "%H:%M")}}</time>
    """
  end

  def input,
    do:
      "rounded-md border border-stone-300 bg-white px-2.5 py-1.5 focus-visible:outline-2 focus-visible:outline-teal-600 user-invalid:border-red-600 dark:border-stone-700 dark:bg-stone-900"

  def button,
    do:
      "rounded-md border border-stone-300 bg-white px-3 py-1.5 font-medium hover:bg-stone-50 focus-visible:outline-2 focus-visible:outline-teal-600 aria-busy:cursor-progress aria-busy:opacity-70 dark:border-stone-700 dark:bg-stone-900 dark:hover:bg-stone-800"

  def main_button,
    do:
      "rounded-md bg-teal-700 px-3 py-1.5 font-medium text-white hover:bg-teal-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal-600 aria-busy:cursor-progress aria-busy:opacity-70"

  # A message that the page shows only while the user waits.
  defp notice,
    do:
      "mt-2 hidden rounded-md bg-stone-900 px-3 py-2 text-white shadow-lg dark:bg-stone-100 dark:text-stone-900"
end
