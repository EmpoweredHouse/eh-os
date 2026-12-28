defmodule Ehos.Alerts do
  @moduledoc """
  Tells the people who look after the installation that the governance plane restarted outside an
  upgrade, or that it refuses callers in number (D-263): a line at `warning` in EHOS's own log, and
  a mail to each administrator of the whole platform, at most one of each kind in an hour.

  Three processes of a governance node do it. `Ehos.Alerts.Alive` writes the node's row each
  minute, `Ehos.Alerts.Refusals` counts what the node refused, and `Ehos.Alerts.Watch` looks at
  both each minute and tells. A console that does not start again tells nobody: only a check from
  outside the server sees that.
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Clock, Ehos.Mailer, Ehos.Repo, Ehos.Telemetry]

  alias Ehos.Alerts.{Alive, Refusals, Servers, Watch}

  @doc """
  The processes a governance node starts, for the server in the pod named `pod`: the count of what
  it refused, always, and the two that write and tell, unless `watch?` is false.
  """
  @spec children(String.t(), boolean()) :: [Supervisor.module_spec()]
  def children(_pod, false), do: [Refusals]

  def children(pod, true) do
    # Of the node, not of the process: one that crashed and started again goes on with its row.
    server = %{id: Ecto.UUID.generate(), pod: pod, started_at: DateTime.utc_now()}
    [Refusals, {Alive, server: server}, {Watch, server: server.id}]
  end

  @doc """
  Counts one connection or request that this node refused to a caller at `address`, written as an
  address. It never waits, and never fails its caller.
  """
  @spec refused(String.t()) :: :ok
  def refused(address), do: Refusals.count(address)

  @doc """
  Writes that the server in the pod named `pod` was asked to stop, so its end is no restart. A
  database that does not answer within 2 seconds is not waited for, and the end is then told.
  """
  @spec stopping(String.t()) :: :ok
  defdelegate stopping(pod), to: Servers
end
