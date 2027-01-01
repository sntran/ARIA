defmodule Board.API do
  @moduledoc """
  The board for programs:

    * `GET /api/tickets` - all tickets, as JSON;
    * `GET /api/tickets/3` - one ticket;
    * `GET /api/export` - a file with one ticket on each line, with gzip;
    * `GET /api/events` - each change, as server-sent events;
    * `POST /api/actions` - an action of `Board.Tickets`, with its signature in the header
      `x-signature`.
  """

  use Web

  alias Board.Tickets

  @ticket URLPattern.new(%{pathname: "/api/tickets/:id"})

  @impl Web
  def fetch(%{method: method} = request, event) do
    url = URL.new(Request.url(request))

    case {method, URL.pathname(url)} do
      {"GET", "/api/tickets"} -> Response.json(Tickets.all())
      {"GET", "/api/tickets/" <> _} -> ticket(URLPattern.exec(@ticket, url))
      {"GET", "/api/events"} -> Board.Feed.fetch(request, event)
      {"GET", "/api/export"} -> export()
      {"POST", "/api/actions"} -> run(request)
      _other -> Response.json(%{"error" => "Not Found"}, status: 404)
    end
  end

  defp ticket(match) do
    ticket = match && Tickets.get(match.pathname.groups["id"])

    if ticket,
      do: Response.json(ticket),
      else: Response.json(%{"error" => "Not Found"}, status: 404)
  end

  defp export do
    # Each line comes when the browser takes it.
    lines = Stream.map(Tickets.all(), &[JSON.encode_to_iodata!(&1), "\n"])

    body =
      lines
      |> Stream.chunk_every(100)
      |> Stream.map(&IO.iodata_to_binary/1)
      |> ReadableStream.from()
      |> ReadableStream.pipe_through(CompressionStream.new("gzip"))

    Response.new(body,
      headers: %{
        "content-type" => "application/gzip",
        "content-disposition" => ~s(attachment; filename="board.jsonl.gz")
      }
    )
  end

  defp run(request) do
    body = await(Request.text(request))

    with true <-
           Board.Signature.valid?("action", body, Headers.get(request.headers, "x-signature")),
         {:ok, %{"action" => _, "by" => by} = action} when is_binary(by) <- JSON.decode(body) do
      case Tickets.run(action) do
        {:ok, ticket} -> Response.json(%{"ticket" => ticket})
        {:error, text} -> Response.json(%{"error" => text}, status: 422)
      end
    else
      false -> Response.json(%{"error" => "The signature is not correct."}, status: 401)
      _other -> Response.json(%{"error" => "The body is not an action."}, status: 400)
    end
  end
end
