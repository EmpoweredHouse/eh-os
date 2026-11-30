defmodule Mix.Tasks.Ehos.Events.Apps do
  @shortdoc "Makes and builds the three applications of Stage 17's closing test"

  @moduledoc """
  Makes `events-a`, `events-b` and `events-c` with the `ehosctl init` eh-os pins, changes them as
  Stage 17's closing test needs, and leaves each one's image, as `docker save` writes it, and its
  manifest in a directory (`Ehos.Dev.EventsApps`).

      $ mix ehos.events.apps /tmp/events-apps

  It needs mise and Docker. CI runs it in the job "Events applications", which holds no token, and
  the closing test reads the directory from `EHOS_EVENTS_APPS`. Without that variable, the test
  runs this itself.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EventsApps

  @impl Mix.Task
  def run([dir]) do
    dir = Path.expand(dir)

    with {:ok, ehosctl} <- Ehosctl.binary(Ehosctl.dir()),
         :ok <- EventsApps.make(dir, ehosctl) do
      Mix.shell().info("The three applications are in #{dir}")
    else
      {:error, reason} -> Mix.raise(reason)
    end
  end

  def run(_args), do: Mix.raise("Usage: mix ehos.events.apps <directory>")
end
