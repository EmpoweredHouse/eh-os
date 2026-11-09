defmodule Ehos.Operator.OneAtATime do
  @moduledoc """
  Runs one pass at a time for each EHOS object, each from the object as it is now (D-65), as a step
  of the operator's pipeline.

  A deployment's pass comes from its own watch, from the periodic reconciliation and from a change
  to anything the operator made for it (`Ehos.Operator.OwnedController`), so two can overlap. Each
  writes the whole status with a forced server-side apply, and a pass working from an older copy
  would drop what the other recorded: a stall, the spec kept, the grants Job. So a pass first
  takes the object, and then reads it again, which reflects whatever the pass before it wrote. An
  object gone by then, or that cannot be read, is left to the next pass.

  A pass never waits for another. One that finds its object taken marks it to be passed over
  again and stops; the pass that holds it, once its status is written, runs one more pass over it,
  however many marked it meanwhile. So bonny's watch streams, which handle their events one after
  another for every object, never stall behind one object, and a burst of events makes one more
  pass rather than one each. A deletion's pass takes nothing: it reads nothing, and writes nothing
  another would.

  `Ehos.Operator.Taken` holds which objects are taken.
  """

  @behaviour Pluggable

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Kube, Taken}

  @impl Pluggable
  def init(opts), do: opts

  @impl Pluggable
  def call(%Axn{action: :delete} = axn, _opts), do: axn

  def call(%Axn{resource: resource} = axn, _opts) do
    if ehos_object?(resource) do
      key = key(resource)

      case Taken.take(key) do
        :taken -> axn |> Axn.register_after_processed(&given_back(&1, key)) |> fresh()
        :held_already -> fresh(axn)
        :busy -> Pluggable.Token.halt(axn)
      end
    else
      axn
    end
  end

  @doc "The key an object is taken by."
  @spec key(map()) :: term()
  def key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  # Once the status is written: the object goes back, and is passed over once more if another
  # pass found it taken.
  defp given_back(%Axn{} = axn, key) do
    _passed =
      with :again <- Taken.give_back(key),
           %Axn{controller: {_module, _opts} = controller} <- axn do
        Bonny.Operator.run({:reconcile, axn.resource}, controller, axn.operator, axn.conn)
      end

    axn
  end

  defp ehos_object?(%{"apiVersion" => api_version}),
    do: String.starts_with?(api_version, Ehos.Cluster.group() <> "/")

  defp ehos_object?(_resource), do: false

  defp fresh(%Axn{resource: resource} = axn) do
    %{"apiVersion" => api_version, "kind" => kind, "metadata" => metadata} = resource

    case Kube.current().get(axn.conn, api_version, kind, metadata["namespace"], metadata["name"]) do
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
