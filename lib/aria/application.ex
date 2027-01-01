defmodule ARIA.Application do
  @moduledoc false
  use Application

  # The scope has the process of each open page, also of the other nodes.
  @impl Application
  def start(_type, _args) do
    pages = %{id: ARIA.Live.Page, start: {:pg, :start_link, [ARIA.Live.Page]}}
    Supervisor.start_link([pages], strategy: :one_for_one, name: ARIA.Supervisor)
  end
end
