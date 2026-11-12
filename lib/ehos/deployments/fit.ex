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
  # the deployments in force, which carry what each asked for: a sentence for each reason, then one
  # that says how to make room, and whose quota it is.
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
  # application `own` asking for `compute` against `held`, the environment's quota and limits. When
  # it does not fit, the last sentence says how to make room (#1524).
  defp room_in(held, environment, own, compute, pods) do
    %{quota: quota, limits: limits, whose: whose} = held
    given = compute |> Room.compute_resources() |> Room.given(limits)

    steady = [Room.footprint(given) | for({id, pod} <- pods.largest, id != own, do: pod)]
    extra = [pods.grants_job | Map.get(pods.each, own, [])]

    container = Room.refusals(given, limits)
    short = Room.shortfalls(quota, steady, extra)

    reasons =
      for(reason <- container, do: "needs.compute in #{environment.name}: #{reason}") ++
        for %{key: key, needed: needed, quota: bound} <- short do
          "#{key}: the applications in #{environment.name} with this one, and room for one " <>
            "rollout, need #{needed}; #{whose}, holds #{bound}"
        end

    found = %{
      container: container,
      short: Enum.map(short, & &1.key),
      steady: steady,
      extra: extra
    }

    {reasons ++ make_room(reasons, held, environment, found), whose}
  end

  # How to make room, as one sentence that ends the reasons, since every reader of the refusal
  # reads the same one and it names whom to ask by capability:
  #
  #   * the installation's ceiling, for the keys that need more than it allows;
  #   * then what the environment's quota and limits come from: its own, set through EHOS; the
  #     chart's; or, for an ephemeral environment, the environment template it was copied from when
  #     it was made, so a template with more room and a new environment from it. A key the copy
  #     does not name follows the ephemeral ceiling, so it is short only beyond the ceiling, and
  #     the ceiling's step alone makes room for it;
  #   * then needs.compute: less of it, or another value where a container is refused, which may
  #     be below the limits' least; nothing where only the count of pods is short.
  defp make_room([], _held, _environment, _found), do: []

  defp make_room(_reasons, held, environment, found) do
    beyond = for %{key: key} <- Room.shortfalls(held.ceiling, found.steady, found.extra), do: key

    steps =
      ceiling_step(beyond, held.source) ++
        change_step(held.source, environment, changed(found), found)

    ["to make room, " <> Enum.join(steps, "; then ") <> compute_step(found)]
  end

  defp ceiling_step([], _source), do: []

  defp ceiling_step(keys, source),
    do: [
      "ask the installation administrator to raise #{ceiling_of(source)} in the Helm chart " <>
        "for #{Enum.join(keys, ", ")}"
    ]

  defp ceiling_of(:own), do: "environments.ceiling"
  defp ceiling_of(:installation), do: "environments.ceiling"
  defp ceiling_of(_ephemeral), do: "environments.ephemeral.ceiling"

  defp change_step(source, environment, what, _found) when source in [:own, :installation],
    do: [
      "ask someone who holds ehos.environment.manage to #{what} of #{environment.name} with " <>
        "ehosctl env quota set or on its page in the console"
    ]

  defp change_step(:ephemeral_installation, _environment, what, _found),
    do: [
      "ask the installation administrator to #{what} for ephemeral environments in the Helm " <>
        "chart, environments.ephemeral"
    ]

  # Only before D-98 could an ephemeral environment have no quota of its own, and then it holds the
  # chart's, read at each check, whatever its template.
  defp change_step({:template, _template}, %{quota: nil} = environment, what, found),
    do: change_step(:ephemeral_installation, environment, what, found)

  defp change_step({:template, template}, environment, _what, found) do
    copied = Map.keys(environment.quota)

    if found.container == [] and Enum.all?(found.short, &(&1 not in copied)),
      do: [],
      else: [
        "ask someone who holds ehos.environment.manage on the whole platform for an " <>
          "environment template with more room than #{template}, then make a new ephemeral " <>
          "environment from it, since #{environment.name} keeps the quota it was made with"
      ]
  end

  defp changed(%{container: [], short: [_ | _]}), do: "raise the quota"
  defp changed(%{container: [_ | _], short: []}), do: "change the limits"
  defp changed(_both), do: "raise the quota and change the limits"

  defp compute_step(%{container: [_ | _]}), do: "; or change needs.compute"

  defp compute_step(%{short: short}),
    do: if(Enum.all?(short, &(&1 == "pods")), do: "", else: "; or ask for less in needs.compute")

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
