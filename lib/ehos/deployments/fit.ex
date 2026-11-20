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
  def room(environment, application, runtime), do: room(environment, [{application, runtime}])

  # D-188, rule 3: an application's deployment and the copies of utility services it brings into a
  # pull request preview are counted together, each in place of what it replaces, with room for one
  # rollout, the largest: their objects are written at once, so a second rollout's pods may wait on
  # the quota until the first is done. The first is the application's; each copy after it is named
  # in its sentences.
  defp room(environment, workloads) do
    held = Quotas.of(environment)
    pods = in_force_pods(in_force_compute(environment), held.limits)

    owns =
      Enum.map(workloads, fn {application, %EhosYaml{compute: compute}} ->
        {application, compute_map(compute)}
      end)

    room_in(held, environment, owns, pods)
  end

  # Of `pods`, the deployments in force there as `in_force_pods/2` counts them, the deployments
  # `owns`, each an application and the compute it asks for, against `held`, the environment's
  # quota and limits. When they do not fit, the last sentence says how to make room (#1524).
  defp room_in(held, environment, owns, pods) do
    %{quota: quota, limits: limits, whose: whose} = held
    ids = for {application, _compute} <- owns, application, do: application.id

    givens =
      for {application, compute} <- owns,
          do: {application, compute |> Room.compute_resources() |> Room.given(limits)}

    steady =
      for({_application, given} <- givens, do: Room.footprint(given)) ++
        for({id, pod} <- pods.largest, id not in ids, do: pod)

    extra = [pods.grants_job | Enum.flat_map(ids, &Map.get(pods.each, &1, []))]

    container =
      for {application, given} <- givens, do: {application, Room.refusals(given, limits)}

    short = Room.shortfalls(quota, steady, extra)
    [_own | copies] = owns
    with_copies = with_copies(for {application, _compute} <- copies, do: application.name)

    reasons =
      for(
        {application, refused} <- container,
        reason <- refused,
        do: "needs.compute#{of_copy(application, owns)} in #{environment.name}: #{reason}"
      ) ++
        for %{key: key, needed: needed, quota: bound} <- short do
          "#{key}: the applications in #{environment.name} with this one#{with_copies}, and " <>
            "room for one rollout, need #{needed}; #{whose}, holds #{bound}"
        end

    container = Enum.flat_map(container, &elem(&1, 1))

    found = %{
      container: container,
      short: Enum.map(short, & &1.key),
      steady: steady,
      extra: extra
    }

    {reasons ++ make_room(reasons, held, environment, found), whose}
  end

  defp with_copies([]), do: ""
  defp with_copies(names), do: " and its copies of #{Enum.join(names, ", ")}"

  # A copy's container is named by its service; the application's own is not.
  defp of_copy(application, [{application, _compute} | _copies]), do: ""
  defp of_copy(application, _owns), do: " of #{application.name}"

  # How to make room, as one sentence that ends the reasons, since every reader of the refusal
  # reads the same one and it names whom to ask by capability:
  #
  #   * the installation's ceiling, for the keys that need more than it allows;
  #   * then what the environment's quota and limits come from, where the quota as it is set is
  #     short too, or a container is refused: its own, set through EHOS; the chart's; or, for an
  #     ephemeral environment, the environment template it was copied from when it was made, so a
  #     template with more room and a new environment from it. A key short only beyond the ceiling,
  #     whether a lowered ceiling holds a quota set above it or the key follows the ceiling,
  #     needs the ceiling's step alone;
  #   * then needs.compute: less of it, or another value where a container is refused, which may
  #     be below the limits' least; nothing where only the count of pods is short.
  defp make_room([], _held, _environment, _found), do: []

  defp make_room(_reasons, held, environment, found) do
    beyond = for %{key: key} <- Room.shortfalls(held.ceiling, found.steady, found.extra), do: key
    set_short = Room.shortfalls(held.set, found.steady, found.extra)

    steps =
      ceiling_step(beyond, held.source) ++
        change_step(held.source, environment, changed(set_short, found.container))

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

  defp change_step(_source, _environment, nil), do: []

  defp change_step(source, environment, what) when source in [:own, :installation],
    do: [
      "ask someone who holds ehos.environment.manage to #{what} of #{environment.name} with " <>
        "ehosctl env quota set or on its page in the console"
    ]

  defp change_step(:ephemeral_installation, _environment, what),
    do: [
      "ask the installation administrator to #{what} for ephemeral environments in the Helm " <>
        "chart, environments.ephemeral"
    ]

  defp change_step({:template, template}, environment, _what),
    do: [
      "ask someone who holds ehos.environment.manage on the whole platform for an environment " <>
        "template with more room than #{template}, then make a new ephemeral environment from " <>
        "it, since #{environment.name} keeps the quota it was made with"
    ]

  # What the environment's source must change: its quota where the quota as it is set is short,
  # its limits where a container is refused; nil where raising the ceiling is enough.
  defp changed([], []), do: nil
  defp changed([_ | _], []), do: "raise the quota"
  defp changed([], [_ | _]), do: "change the limits"
  defp changed(_quota, _limits), do: "raise the quota and change the limits"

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
          not match?(
            {[], _whose},
            room_in(held, environment, [{%Application{id: id}, compute}], pods)
          ),
          do: id

    if unfit == [],
      do: [],
      else:
        Repo.all(from a in Application, where: a.id in ^unfit, order_by: a.name, select: a.name)
  end

  # The same, under the environment's lock, as the decision refuses it: its reasons recorded.
  @spec roomy(Environment.t(), Application.t() | nil, EhosYaml.t()) ::
          :ok | {:error, :no_room, [{:details, map()}]}
  def roomy(environment, application, runtime), do: roomy(environment, [{application, runtime}])

  @doc """
  Whether `workloads` fit `environment` together, as `roomy/3` asks of one: an application's
  deployment first, then each copy of a utility service it brings into a pull request preview
  (D-188, rule 3), whose services the refusal names.
  """
  @spec roomy(Environment.t(), [{Application.t() | nil, EhosYaml.t()}]) ::
          :ok | {:error, :no_room, keyword()}
  def roomy(environment, [_own | copies] = workloads) do
    case room(environment, workloads) do
      {[], _whose} ->
        :ok

      {reasons, _whose} ->
        {:error, :no_room, details: Map.merge(%{"room" => reasons}, copied(copies))}
    end
  end

  defp copied([]), do: %{}
  defp copied(copies), do: %{"services" => for({service, _runtime} <- copies, do: service.name)}
end
