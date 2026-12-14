defmodule Ehos.Deployments.Granting do
  @moduledoc """
  Since when each grant of a subscription is in force (D-226), added to a deployment's object when
  it is written, as mapped domains and service agreements are (`Ehos.Deployments.Serving`,
  `Ehos.Deployments.Calling`): the recorded spec stays as it was decided.

  The time is `Ehos.Applications.grants_in_force/1`'s, or the one the object already carries when
  that is later, as after a restore of the governance plane's database from a backup: the
  definition refuses a write that moves a consumer's time earlier. The deployments' poller writes
  the deployment in force again once its object does not carry them, so the times reach an object
  written before them without a new deployment.
  """

  alias Ehos.Applications
  alias Ehos.Deployments.{Cluster, Deployment}

  @typedoc """
  The grants' times of each application and environment, as `grants/1` reads them, and the pairs
  with a grant whose time a change of the version may have broken (D-228).
  """
  @type grants :: %{
          times: %{{Ecto.UUID.t(), Ecto.UUID.t()} => %{{String.t(), String.t()} => DateTime.t()}},
          stale: MapSet.t({Ecto.UUID.t(), Ecto.UUID.t()})
        }

  @doc "The grants' times of the deployments `deployments`, read once: the poller reads them each pass."
  @spec grants([Deployment.t()]) :: grants()
  def grants(deployments) do
    pairs = deployments |> Enum.map(&pair/1) |> Enum.uniq()
    %{times: Applications.grants_in_force(pairs), stale: Applications.stale_grants(pairs)}
  end

  @doc """
  Whether `deployment`'s object must be written again for its grants (D-228): it subscribes, and a
  grant of its pair has a time a change of the version may have broken, which only its writer
  decides again. A stale grant and no time look alike in the spec, as when an older governance
  plane wrote the object without the times.
  """
  @spec stale?(grants(), Deployment.t()) :: boolean()
  def stale?(%{stale: stale}, %Deployment{} = deployment),
    do: match?([_ | _], deployment.spec["subscribes"]) and MapSet.member?(stale, pair(deployment))

  @doc """
  `spec`, a spec of `deployment`, with since when each grant of its subscriptions is in force:
  read here, with the object's spec when the deployment has any grant. For the writer of the
  object, under its lock: a time a change of the version may have broken takes a new one first
  (`Ehos.Applications.grants_current/2`).
  """
  @spec with_granted(map(), Deployment.t()) :: map()
  def with_granted(spec, %Deployment{} = deployment) do
    # D-228: a time a change of the version may have broken is replaced before it is written. A
    # spec that subscribes to nothing, as a preview's copy of a utility service, takes no row.
    times =
      if match?([_ | _], spec["subscribes"]),
        do: current(deployment),
        else: %{}

    carried =
      if Map.has_key?(times, pair(deployment)), do: carried(deployment.object)

    with_granted(spec, deployment, %{times: times, stale: MapSet.new()}, carried)
  end

  @doc """
  `with_granted/2` with the grants `grants/1` read before, and `carried`, the spec the object
  carries now, or nil when it has none.
  """
  @spec with_granted(map(), Deployment.t(), grants(), map() | nil) :: map()
  def with_granted(spec, %Deployment{} = deployment, grants, carried),
    do: Cluster.put_granted(spec, Map.get(grants.times, pair(deployment), %{}), carried)

  defp pair(deployment), do: {deployment.application_id, deployment.environment_id}

  defp current(deployment) do
    case Applications.grants_current(deployment.application_id, deployment.environment_id) do
      empty when empty == %{} -> %{}
      grants -> %{pair(deployment) => grants}
    end
  end

  # An object that cannot be read carries nothing known: the definition refuses a write that moves
  # a time earlier, and the poller writes again.
  defp carried(object) do
    case Cluster.current().deployment_spec(object) do
      {:ok, spec} -> spec
      {:error, _reason} -> nil
    end
  end
end
