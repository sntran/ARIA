defmodule Board.Layout do
  @moduledoc "The document around each page, and the components of the pages."

  import ARIA.Template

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
        <link rel="stylesheet" href="/assets/board.css">
        <script type="module" src="/assets/board.js"></script>
      </head>
      <body class="min-h-dvh bg-stone-100 text-stone-900 dark:bg-stone-950 dark:text-stone-100">{{page}}</body>
    </html>
    """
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
      "rounded-md border border-stone-300 bg-white px-3 py-1.5 font-medium hover:bg-stone-50 focus-visible:outline-2 focus-visible:outline-teal-600 dark:border-stone-700 dark:bg-stone-900 dark:hover:bg-stone-800"

  def main_button,
    do:
      "rounded-md bg-teal-700 px-3 py-1.5 font-medium text-white hover:bg-teal-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal-600"
end
