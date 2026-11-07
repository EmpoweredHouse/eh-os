defmodule EhosWeb.LinkRequests do
  @moduledoc """
  What the log-in page asks for, a sign-in link or a reset, run apart from the page's process after
  it answers (D-163, #1320), so that neither the time of the answer nor that of the next one says
  whether the address is someone's. The application starts the supervisor under this name, with at
  most so many requests at once; past it a request is dropped, the page answers the same, and the
  drop is logged.
  """

  require Logger

  @doc "Runs `request` in a task of its own, or drops it, logged, when too many run already."
  @spec start((-> term())) :: :ok
  def start(request) when is_function(request, 0) do
    case Task.Supervisor.start_child(__MODULE__, request) do
      {:ok, _pid} ->
        :ok

      {:error, :max_children} ->
        Logger.warning("a request of the log-in page was dropped: too many run")
    end

    :ok
  end
end
