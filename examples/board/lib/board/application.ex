defmodule Board.Application do
  @moduledoc """
  Starts the data and the server. The variables of the environment:

    * `PORT` - the port of the server, by default 4000;
    * `SECRET` - the key of the signatures, by default a new one for each start;
    * `LEADER` - the URL of a different board: this server then shows the same tickets, and
      sends each change there. The two servers need the same `SECRET`.
  """

  use Application

  @port Application.compile_env!(:board, :port)
  @tickets ["Write the guide", "Measure the page with 1,000 tickets", "Ask for a review"]

  @impl Application
  def start(_type, _options) do
    port = if port = System.get_env("PORT"), do: String.to_integer(port), else: @port
    leader = System.get_env("LEADER")
    :ok = Board.Signature.start(System.get_env("SECRET"))

    # An open page is a connection with no end: a stop of the server does not wait for it.
    options = [shutdown_timeout: 500]

    children =
      [
        {Board.Tickets, if(leader, do: [], else: @tickets)},
        Board.People,
        Board.Import,
        Board.Feed
      ] ++
        if(leader, do: [{Board.Leader, leader}], else: []) ++
        [{Bandit, plug: Board, ip: :loopback, port: port, thousand_island_options: options}]

    Supervisor.start_link(children, strategy: :one_for_one, name: Board.Supervisor)
  end
end
