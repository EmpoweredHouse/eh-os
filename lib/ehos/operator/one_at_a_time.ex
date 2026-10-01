defmodule Ehos.Operator.OneAtATime do
  @moduledoc """
  A step of the operator's pipeline: one pass at a time for each EHOS object, each from the object
  as it is now.

  A deployment's pass comes from its own watch, from the periodic reconciliation and from a change
  to anything the operator made for it (`Ehos.Operator.OwnedController`), so two can overlap. Each
  writes the whole status with a forced server-side apply, and a pass working from an older copy
  would drop what the other recorded: a stall, the spec kept, the grants Job (D-65). So a pass
  takes a lock on its object, held until its status is written, and then reads the object again,
  which reflects whatever the pass before it wrote. An object gone by then, or that cannot be
  read, is left to the next pass.

  Only one replica of the operator acts at a time (the leader-election lease), so the lock is the
  node's own. A pass that crashes releases it with its process.
  """

  @behaviour Pluggable

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.Kube

  @impl Pluggable
  def init(opts), do: opts

  @impl Pluggable
  def call(%Axn{resource: resource} = axn, _opts) do
    if ehos_object?(resource) do
      lock = {lock_id(resource), self()}
      true = :global.set_lock(lock, [node()])

      axn
      |> Axn.register_after_processed(fn axn ->
        :global.del_lock(lock, [node()])
        axn
      end)
      |> fresh()
    else
      axn
    end
  end

  @doc "The lock a pass over `resource` holds."
  @spec lock_id(map()) :: term()
  def lock_id(%{"kind" => kind, "metadata" => metadata}),
    do: {__MODULE__, kind, metadata["namespace"], metadata["name"]}

  defp ehos_object?(%{"apiVersion" => api_version}),
    do: String.starts_with?(api_version, Ehos.Cluster.group() <> "/")

  defp ehos_object?(_resource), do: false

  # A deletion's object is gone already: there is nothing newer to read.
  defp fresh(%Axn{action: :delete} = axn), do: axn

  defp fresh(%Axn{resource: resource} = axn) do
    %{"apiVersion" => api_version, "kind" => kind, "metadata" => metadata} = resource

    case Kube.impl().get(axn.conn, api_version, kind, metadata["namespace"], metadata["name"]) do
      {:ok, current} ->
        %{axn | resource: current}

      {:error, :not_found} ->
        Pluggable.Token.halt(axn)

      # Unreadable now: no pass from an older copy. The next event or periodic pass tries again.
      {:error, reason} ->
        Logger.warning("Reading #{kind} #{metadata["name"]}: #{Ehos.Cluster.describe(reason)}")
        Pluggable.Token.halt(axn)
    end
  end
end
