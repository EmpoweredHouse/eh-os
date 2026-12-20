defmodule Ehos.Dev.Chart.Operator do
  @moduledoc """
  The pods the operator makes, as `Ehos.Dev.Chart.Usage` checks them, read from the eh-os functions
  that build their resources (D-241).

  The developer tools compile without eh-os (D-159), so the functions are called by name once eh-os
  is loaded, as it is when `mix ehos.chart.check` runs from eh-os's root.

  The check counts one pod of each kind. An installation runs a bus proxy and an egress proxy for
  each application in each environment, outside every environment's quota, so each one more
  takes its request from the server beside the chart's: the room it needs is the installation's
  capacity, not the chart's (#1736).
  """

  alias Ehos.Dev.Chart.Usage

  # Each pod: what it is, the reference usage file's names for it, the function that gives its
  # container's resources, whether it runs EHOS's release, and how its memory is sized.
  @pods [
    {"a grants or reclaim Job (Ehos.Cluster.Room)", ~r{^ehos-env-[^/]+/ehos-(grants|reclaim)-},
     {Ehos.Cluster.Room, :grants_job}, true,
     {:source,
      "a short Job the sampler saw once; Ehos.Cluster.Room says why it asks for what it does"}},
    {"a bus proxy (Ehos.Operator.BusProxy)", ~r{^ehos-bus/}, {Ehos.Operator.BusProxy, :resources},
     true, {:unmeasured, "the reference installation's one application uses no events (#1972)"}},
    {"an egress proxy (Ehos.Operator.EgressProxy)", ~r{^ehos-egress/},
     {Ehos.Operator.EgressProxy, :resources}, false,
     {:unmeasured, "the reference installation's application reaches no host outside it"}}
  ]

  @doc """
  The operator's pods, one of each kind, or why they cannot be read: eh-os is not loaded, or no
  longer has one of the functions.
  """
  @spec pods() :: {:ok, [Usage.pod()]} | {:error, String.t()}
  def pods do
    missing =
      for {_what, _matches, {module, function}, _beam, _sized} <- @pods,
          not exported?(module, function),
          do: "#{inspect(module)}.#{function}/0"

    case missing do
      [] ->
        {:ok, Enum.map(@pods, &pod/1)}

      _missing ->
        {:error,
         "eh-os's #{Enum.join(missing, ", ")} cannot be read: run `mix ehos.chart.check` from eh-os's root"}
    end
  end

  defp exported?(module, function),
    do: Code.ensure_loaded?(module) and function_exported?(module, function, 0)

  defp pod({what, matches, {module, function}, beam, sized}) do
    %{
      name: what,
      matches: matches,
      replicas: 1,
      containers: [%{"name" => "main", "resources" => apply(module, function, [])}],
      init: [],
      beam: beam,
      sized: sized
    }
  end
end
