defmodule Board do
  @moduledoc "The router of the board."

  use Plug.Router

  plug :security
  plug Plug.Static, at: "/", from: :board, only: ["assets"]
  plug :match
  plug :dispatch

  get "/", to: Board.Home
  post "/", to: Board.Home
  match "/tickets/:id", to: Board.TicketPage
  post "/session", to: Web, init_opts: Board.Session
  forward "/api", to: Web, init_opts: Board.API
  match _, do: send_resp(conn, 404, "Not Found")

  # The pages have no script and no style in the HTML: the policy permits only the files
  # of this server. The icon is in the HTML.
  @policy "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; " <>
            "img-src data:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"

  defp security(conn, _options) do
    conn
    |> put_resp_header("content-security-policy", @policy)
    |> put_resp_header("referrer-policy", "same-origin")
    |> put_resp_header("x-content-type-options", "nosniff")
  end
end
