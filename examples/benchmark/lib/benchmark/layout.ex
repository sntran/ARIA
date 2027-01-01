defmodule Benchmark.Layout do
  @moduledoc "The same document for the two libraries."

  use Phoenix.Component
  import ARIA.Template, only: [sigil_HTML: 2]

  @style """
  :root { color-scheme: light dark; font: 1rem/1.5 system-ui; accent-color: teal }
  :root { background: Canvas; color: CanvasText }
  th { text-align: start; font-weight: normal }
  body { max-inline-size: 44rem; margin: 1rem auto; padding-inline: 1rem }
  table { inline-size: 100% }
  button, input { font: inherit }
  """

  # With `ARIA.Live`.
  def document(title, page) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>{{title}}</title>
        <style><%= ARIA.Template.raw(@style) %></style>
      </head>
      <body>{{page}}</body>
    </html>
    """
  end

  # With LiveView.
  def root(assigns) do
    assigns = assign(assigns, :style, @style)

    ~H"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <meta name="csrf-token" content={Plug.CSRFProtection.get_csrf_token()}>
        <.live_title>{assigns[:page_title]}</.live_title>
        <style><%= Phoenix.HTML.raw(@style) %></style>
        <script defer src="/live_view.js"></script>
      </head>
      <body>{@inner_content}</body>
    </html>
    """
  end
end
