defmodule Ehos.Deployments.Fit do
  @moduledoc false

  # Whether a deployment fits its environment's quota, with room for one rollout (D-143), as the
  # preview says it and the decision refuses it. Its callers name Ehos.Deployments.

  alias Ehos.Applications.{Application, EhosYaml}
  alias Ehos.Cluster.Room
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, Quotas}
  alias Ehos.Repo

  import Ecto.Query, only: [from: 2]

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()

  # D-143: whether the environment has room for the deployment: its container within the limits,
  # and the steady state, one pod of each application in force there with this one in place of
  # what it replaces, with room for one more pod, the largest of those, of its own deployments in
  # force and of the grants Job, within every key the quota bounds (`Ehos.Cluster.Room`). Read from the specs of
  # the deployments in force, which carry what each asked for: a sentence for each reason, and whose
  # quota it is.
  @spec room(Environment.t(), Application.t() | nil, EhosYaml.t()) :: {[String.t()], String.t()}
  def room(environment, application, %EhosYaml{compute: compute}) do
    held = Quotas.of(environment)

    room_in(
      held,
      environment,
      application && application.id,
      compute_map(compute),
      in_force_pods(in_force_compute(environment), held.limits)
    )
  end

  # Of `pods`, the deployments in force there as `in_force_pods/2` counts them, a deployment of
  # application `own` asking for `compute` against `held`, the environment's quota and limits.
  defp room_in(held, environment, own, compute, pods) do
    %{quota: quota, limits: limits, whose: whose} = held
    given = compute |> Room.compute_resources() |> Room.given(limits)

    steady = [Room.footprint(given) | for({id, pod} <- pods.largest, id != own, do: pod)]
    extra = [pods.grants_job | Map.get(pods.each, own, [])]

    reasons =
      for(
        reason <- Room.refusals(given, limits),
        do: "needs.compute in #{environment.name}: #{reason}"
      ) ++
        for %{key: key, needed: needed, quota: bound} <- Room.shortfalls(quota, steady, extra) do
          "#{key}: the applications in #{environment.name} with this one, and room for one " <>
            "rollout, need #{needed}; #{whose}, holds #{bound}"
        end

    {reasons, whose}
  end

  # What each deployment in force, and the grants Job, takes under `limits`, counted once (#1021):
  # each application's pods, of which a deployment of it replaces whichever runs, and the largest of
  # them, key by key, since any may be the one running, which is what the application counts at
  # beside another's.
  defp in_force_pods(rows, limits) do
    each =
      Enum.group_by(
        rows,
        &elem(&1, 0),
        fn {_id, asked} ->
          asked |> Room.compute_resources() |> Room.given(limits) |> Room.footprint()
        end
      )

    %{
      each: each,
      largest: Map.new(each, fn {id, pods} -> {id, Room.largest(pods)} end),
      grants_job: Room.footprint(Room.given(Room.grants_job(), limits))
    }
  end

  defp compute_map(nil), do: nil
  defp compute_map(%EhosYaml.Compute{} = compute), do: EhosYaml.Compute.to_map(compute)

  # What the deployments in force in `environment` ask for, as their specs carry it, each with its
  # application's id, the latest of each application first. Only `compute` is read.
  defp in_force_compute(environment) do
    Repo.all(
      from d in Deployment,
        where: d.environment_id == ^environment.id and d.state in @in_force,
        order_by: [asc: d.application_id, desc: d.inserted_at, desc: d.id],
        select: {d.application_id, fragment("?->'compute'", d.spec)}
    )
  end

  @spec no_longer_fit(Environment.t()) :: [String.t()]
  def no_longer_fit(%Environment{} = environment) do
    rows = in_force_compute(environment)
    held = Quotas.of(environment)
    pods = in_force_pods(rows, held.limits)

    unfit =
      for {id, compute} <- Enum.uniq_by(rows, &elem(&1, 0)),
          not match?({[], _whose}, room_in(held, environment, id, compute, pods)),
          do: id

    if unfit == [],
      do: [],
      else:
        Repo.all(from a in Application, where: a.id in ^unfit, order_by: a.name, select: a.name)
  end

  # The same, under the environment's lock, as the decision refuses it: its reasons recorded.
  @spec roomy(Environment.t(), Application.t() | nil, EhosYaml.t()) ::
          :ok | {:error, :no_room, [{:details, map()}]}
  def roomy(environment, application, runtime) do
    case room(environment, application, runtime) do
      {[], _whose} -> :ok
      {reasons, _whose} -> {:error, :no_room, details: %{"room" => reasons}}
    end
  end
end
