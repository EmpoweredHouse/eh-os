defmodule Ehos.Deployments.Calling do
  @moduledoc """
  What the service agreements that hold (D-175) add to a deployment's object when it is written,
  as mapped domains are added (`Ehos.Deployments.Serving`): the recorded spec stays as it was
  decided.

  - On a utility service's object, `callers`: the applications whose service agreement holds
    there, sorted, whose pods the operator admits to the service's.
  - On an application's object, `calls`: each utility service its spec asks for whose service
    agreement holds there and that serves an entry there, with that entry and its port, sorted,
    which the operator gives the workload as `EHOS_SERVICE_<NAME>_URL`.

  The deployments' poller writes the deployment in force again once its object no longer carries
  them, so giving or withdrawing a service agreement reaches the cluster without a new deployment.
  """

  alias Ehos.Deployments.Deployment
  alias Ehos.Services.Agreements

  @typedoc """
  The service agreements that hold, as `with_calls/3` reads them: the callers of each service, and
  the address of each service an application may call, by its name, each by the service's or the
  application's id and the environment's.
  """
  @type links :: %{
          callers: %{{Ecto.UUID.t(), Ecto.UUID.t()} => [String.t()]},
          calls: %{{Ecto.UUID.t(), Ecto.UUID.t()} => %{String.t() => map()}}
        }

  @doc "The service agreements that hold everywhere, read once: the poller reads them each pass."
  @spec links() :: links()
  def links do
    holding = Agreements.holding()

    callers =
      holding
      |> Enum.group_by(&{&1.service_id, &1.environment_id}, & &1.application)
      |> Map.new(fn {key, names} -> {key, names |> Enum.uniq() |> Enum.sort()} end)

    calls =
      for %{address: %{entry: entry, port: port}} = held <- holding, reduce: %{} do
        calls ->
          call = %{"service" => held.service, "entry" => entry, "port" => port}

          Map.update(
            calls,
            {held.application_id, held.environment_id},
            %{held.service => call},
            &Map.put(&1, held.service, call)
          )
      end

    %{callers: callers, calls: calls}
  end

  @doc """
  `spec`, a spec of `deployment`, with what the service agreements that hold there add to it:
  `callers` on a utility service's, `calls` on an application's; without the key when there is
  nothing to add. `links` is what `links/0` gives, read here when not given.
  """
  @spec with_calls(map(), Deployment.t()) :: map()
  def with_calls(spec, %Deployment{} = deployment), do: with_calls(spec, deployment, links())

  @doc "`with_calls/2` with the service agreements `links/0` read before."
  @spec with_calls(map(), Deployment.t(), links()) :: map()
  def with_calls(%{"kind" => "service"} = spec, %Deployment{} = deployment, links) do
    case Map.get(links.callers, {deployment.application_id, deployment.environment_id}, []) do
      [] -> Map.delete(spec, "callers")
      callers -> Map.put(spec, "callers", callers)
    end
  end

  def with_calls(spec, %Deployment{} = deployment, links) do
    agreed = Map.get(links.calls, {deployment.application_id, deployment.environment_id}, %{})

    case for(name <- Enum.sort(Map.get(spec, "services", [])), call = agreed[name], do: call) do
      [] -> Map.delete(spec, "calls")
      calls -> Map.put(spec, "calls", calls)
    end
  end
end
