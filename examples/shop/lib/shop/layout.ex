defmodule Shop.Layout do
  @moduledoc "The document around each page of the shop."

  import ARIA.Template

  # `head` has the elements that only one page has.
  def document(title, page, head \\ nil) do
    ~HTML"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>{{title}}</title>
        {{head}}
        <style>
          :root { color-scheme: light dark; font: 1rem/1.5 system-ui; accent-color: teal }
          body { max-inline-size: 40rem; margin: 2rem auto; padding-inline: 1rem }
          form { margin-block: 1rem }
          table { inline-size: 100% }
          button, input { font: inherit }
          output { font-variant-numeric: tabular-nums }
        </style>
      </head>
      <body>{{page}}</body>
    </html>
    """
  end
end
