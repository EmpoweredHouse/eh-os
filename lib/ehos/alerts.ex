defmodule Ehos.Alerts do
  @moduledoc """
  Tells the people who look after the installation that the governance plane restarted outside an
  upgrade, that it refuses callers in number (D-263), or that many roles changed through an
  application (D-267): a line at `warning` in EHOS's own log, and a mail to each administrator of
  the whole platform, at most one of each kind in an hour.

  Three processes of a governance node do it. `Ehos.Alerts.Alive` writes the node's row each
  minute, `Ehos.Alerts.Refusals` counts what the node refused, and `Ehos.Alerts.Watch` looks at
  both each minute and tells. A console that does not start again tells nobody: only a check from
  outside the server sees that.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Clock,
      Ehos.Grants,
      Ehos.Mailer,
      Ehos.Repo,
      Ehos.Telemetry
    ]

  alias Ehos.Alerts.{Alive, Refusals, Servers, Watch}

  @typedoc "One server of the governance plane, from its start to its end."
  @type server :: %{id: Ecto.UUID.t(), pod: String.t(), started_at: DateTime.t()}

  @doc """
  A server that starts now in the pod named `pod`. Made once as a node starts, and not by a process:
  one that crashed and started again goes on with its row.
  """
  @spec server(String.t()) :: server()
  def server(pod), do: %{id: Ecto.UUID.generate(), pod: pod, started_at: DateTime.utc_now()}

  @doc """
  The processes a governance node starts, for `server`: the count of what it refused, always, and
  the two that write and tell, unless `watch?` is false.
  """
  @spec children(server(), boolean()) :: [Supervisor.module_spec()]
  def children(server, watch?)
  def children(_server, false), do: [Refusals]

  def children(server, true),
    do: [Refusals, {Alive, server: server}, {Watch, server: server.id}]

  @doc """
  Counts one connection or request that this node refused to a caller at `address`, written as an
  address. It never waits, and never fails its caller.
  """
  @spec refused(String.t()) :: :ok
  def refused(address), do: Refusals.count(address)

  @doc """
  Writes that `server` was asked to stop, so its end is no restart: in its own row, made now when
  it is not written yet, and never in that of an earlier server of its pod. A database that does
  not answer within 2 seconds is not waited for, and the end is then told.
  """
  @spec stopping(server()) :: :ok
  defdelegate stopping(server), to: Servers
end
