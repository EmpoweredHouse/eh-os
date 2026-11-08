defmodule Ehos.DeploymentIdentities.Refusals do
  @moduledoc """
  The exchanges refused before their repository is known to be trusted, and, of a trusted
  repository, those past its limit and the runs of an unlinked account beyond the one each that is
  a row, counted on this node and written once a minute (D-110, "What is recorded", amending
  D-39).

  Anyone can send one, and any GitHub user can mint a valid token for an installation's issuer
  URL from as many repositories as they make, so they are not written one row a request. Each
  node counts them per reason, with a sample of at most ten key ids and ten repository ids, and
  every minute inserts one `deployment_identity.exchange_refused` row per reason with its count.
  A row is inserted once and never updated, as the record is append-only. A count a node holds when
  it stops is lost.
  """

  use GenServer

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Audit

  @action "deployment_identity.exchange_refused"
  @sample 10
  @max_bytes 255

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts one refusal for `reason`, with the key id and the repository id it named, if any. Never
  blocks the exchange; without the counter running, nothing is counted.
  """
  @spec count(atom(), String.t() | nil, pos_integer() | nil) :: :ok
  def count(reason, kid, repository_id) when is_atom(reason) do
    GenServer.cast(__MODULE__, {:count, reason, sampled(kid), repository_id})
  end

  @doc "Writes what has been counted since the last write, one row per reason, and starts again."
  @spec flush() :: :ok
  def flush do
    __MODULE__ |> GenServer.call(:take) |> record()
  end

  @doc false
  # The rows for `counts`, inserted by the caller.
  @spec record(map()) :: :ok
  def record(counts) do
    Enum.each(counts, fn {reason, %{count: count, kids: kids, repositories: repositories}} ->
      Audit.refused(%Scope{via: :api}, @action, reason,
        details: %{
          "count" => count,
          "kids" => Enum.sort(kids),
          "repository_ids" => Enum.sort(repositories)
        }
      )
    end)
  end

  @impl true
  def init(opts) do
    # `flush: false`: what it counted is written only when asked (`flush/0`), as the tests do.
    _ =
      if Keyword.get(opts, :flush, true),
        do: :timer.send_interval(:timer.minutes(1), :flush)

    {:ok, %{}}
  end

  @impl true
  def handle_cast({:count, reason, kid, repository_id}, counts) do
    counted =
      Map.update(
        counts,
        reason,
        %{count: 1, kids: sample([], kid), repositories: sample([], repository_id)},
        fn counted ->
          %{
            count: counted.count + 1,
            kids: sample(counted.kids, kid),
            repositories: sample(counted.repositories, repository_id)
          }
        end
      )

    {:noreply, counted}
  end

  @impl true
  def handle_call(:take, _from, counts), do: {:reply, counts, %{}}

  @impl true
  # A write that fails, the database away, loses that minute's counts, not the counter.
  def handle_info(:flush, counts) do
    record(counts)
    {:noreply, %{}}
  rescue
    exception ->
      Logger.error("Refused exchanges could not be recorded: #{inspect(exception.__struct__)}")
      {:noreply, %{}}
  end

  defp sample(sample, nil), do: sample

  defp sample(sample, value) do
    if value in sample or length(sample) >= @sample, do: sample, else: [value | sample]
  end

  defp sampled(kid) when is_binary(kid), do: binary_part(kid, 0, min(byte_size(kid), @max_bytes))
  defp sampled(_kid), do: nil
end
