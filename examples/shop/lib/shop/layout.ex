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
          :root { background: Canvas; color: CanvasText }
          body { max-inline-size: 40rem; margin: 2rem auto; padding-inline: 1rem }
          form { margin-block: 1rem }
          table { inline-size: 100%; text-align: start }
          th { text-align: start; font-weight: normal }
          thead { font-size: .875rem }
          button, input { font: inherit }
          output { font-variant-numeric: tabular-nums }
          button[aria-busy="true"] { cursor: progress; opacity: .7 }
          [role="status"] { position: fixed; inset-block-end: 0; background: Canvas }
          .busy, .connecting { display: none }
          :root:has(button[aria-busy="true"]) .busy { display: inline }
          :root:has(aria-live[connecting]) .connecting { display: inline }
        </style>
      </head>
      <body>
        <main>{{page}}</main>
        <p role="status">
          <span class="busy">Please wait.</span>
          <span class="connecting">The connection is lost. The page connects again.</span>
        </p>
      </body>
    </html>
    """
  end
end
