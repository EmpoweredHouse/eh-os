defmodule Ehos.Operator.Rollout do
  @moduledoc """
  Says what an `EhosDeployment`'s rollout has come to, and what the operator applies next (D-65).
  Pure: the controller reads the `Deployment` and its pods, and writes what this returns.

  The operator applies the workload made from one of three sources (`source/1`):

    * `{:spec, spec}`: the deployment's spec, as long as its generation has not stalled;
    * `{:restore, spec}`: once the spec's rollout was reported stalled, the spec that was last
      available, `status.lastAvailable`, which it applies in its place, its `Service`s, routes and
      network rule with it;
    * `:scaled_to_zero`: once a first deployment's rollout stalled, with nothing to put back, the
      spec's `Deployment` with no replica, which stops its migrate init container.

  A generation stalls when the `Deployment` made from it reports `Progressing` `False` with
  `ProgressDeadlineExceeded` (`stalled?/2`): its rollout did not become ready within
  `progressDeadlineSeconds`. The operator records the generation as `status.stalled`, and the
  decision it carries, `spec.deployment`, as `status.stalledDeployment`, and never applies that
  decision again (D-185): a spec that carries it is stalled whatever its generation, since the
  governance plane writes the same decision again when the mapped domains or service agreements it
  adds move on. A later decision has another id.

  The `Deployment` carries the generation it was made from, and whether it was put back, in the
  annotation `#{"ehos.empowered.house/generation"}`, so what it reports is never read as the
  rollout of another generation.

  A rollout of a decision that was available already is never its stall: a restart, or the same
  decision written again with other mapped domains or service agreements, which can change the pod
  template too. It is reported as not progressing, and nothing is put back.

  The status (`status/5`):

    * `image`: the digest every serving pod of the `Deployment`'s current pod template reports in
      `imageID`, once there are as many as it wants;
    * `deployment`: the spec's `deployment`, the governance plane's id for the decision it carries;
    * `Available`: `True` once the source's rollout is complete, every replica available, and, for
      the spec, `image` its digest; `False` otherwise, with why;
    * `Progressing`: `False` with `ProgressDeadlineExceeded` once the generation stalled, `True`
      otherwise;
    * `lastAvailable`: the spec, once it is available.
  """

  alias Ehos.Operator.Condition

  @annotation "ehos.empowered.house/generation"
  @stalled "ProgressDeadlineExceeded"

  @typedoc "What the operator applies."
  @type source() :: {:spec, map()} | {:restore, map()} | :scaled_to_zero

  @typedoc "What the `Deployment` and its pods say, read once this pass has applied."
  @type observation() :: %{
          made_from: String.t() | nil,
          complete?: boolean(),
          wanted: non_neg_integer(),
          image: String.t() | nil,
          progressing: {String.t(), String.t()} | nil
        }

  @doc "The annotation on the `Deployment` naming the generation it was made from."
  @spec annotation() :: String.t()
  def annotation, do: @annotation

  @doc """
  What the operator applies for `resource`, an `EhosDeployment`, given `deployment`, its
  `Deployment` as the API server returned it before this pass, or nil: `{:stalled, source}` when
  the spec's rollout has just been reported stalled, which the status then records (`stall/2`);
  `{:carried, source}` when a stall recorded before is recorded again, for a later generation of
  the same decision or with the decision a stall recorded before it named none (D-185); or
  `{:ok, source}`.
  """
  @spec next(map(), map() | nil) :: {:ok | :stalled | :carried, source()}
  def next(resource, deployment) do
    status = resource["status"] || %{}

    case source(resource) do
      {:spec, _spec} = source ->
        if stalled?(resource, deployment),
          do: {:stalled, source(Map.put(resource, "status", stall(status, resource)))},
          else: {:ok, source}

      # D-185: the stalled decision written again with what the governance plane adds, or a stall
      # recorded before `stalledDeployment` was: recorded again for this generation.
      put_back ->
        if stall(status, resource) == status, do: {:ok, put_back}, else: {:carried, put_back}
    end
  end

  @doc "Which spec the operator applies for `resource`, an `EhosDeployment` (D-65)."
  @spec source(map()) :: source()
  def source(resource) do
    status = resource["status"] || %{}

    cond do
      not stalled_spec?(resource) -> {:spec, resource["spec"]}
      keepable?(status["lastAvailable"], resource["spec"]) -> {:restore, status["lastAvailable"]}
      true -> :scaled_to_zero
    end
  end

  # D-185: the generation recorded stalled, or another generation of the decision that stalled.
  defp stalled_spec?(resource) do
    status = resource["status"] || %{}
    decision = get_in(resource, ["spec", "deployment"])

    status["stalled"] == generation(resource) or
      (is_binary(decision) and status["stalledDeployment"] == decision)
  end

  # Only the operator writes the status, and only from a spec the definition held to its rules,
  # which do not reach the status. So a spec kept there is put back only for the same application
  # and environment, with the same binding, which a spec never changes. D-170: a later spec may say
  # the binding's data was ready, which an earlier one did not, and the definition lets it.
  defp keepable?(%{} = kept, spec),
    do:
      kept["application"] == spec["application"] and kept["environment"] == spec["environment"] and
        bound_to(kept["data"]) == bound_to(spec["data"])

  defp keepable?(_kept, _spec), do: false

  defp bound_to(%{} = data), do: Map.delete(data, "ready")
  defp bound_to(data), do: data

  @doc """
  Whether `deployment`, the `Deployment` as the API server returned it, reports the rollout of
  `resource`'s current spec stalled. A `Deployment` made from another generation, or put back, or
  whose controller has not seen its latest template, says nothing about it; nor does a later
  rollout of a spec that was available already, such as a restart, or the same decision written
  again with other mapped domains or service agreements: that decision was not refused.
  """
  @spec stalled?(map(), map() | nil) :: boolean()
  def stalled?(resource, %{} = deployment) do
    made_from(deployment) == Integer.to_string(generation(resource)) and
      observed?(deployment) and
      match?({"False", @stalled}, progressing(deployment)) and
      not available_before?(resource)
  end

  def stalled?(_resource, nil), do: false

  # The decision that was available: the governance plane writes a decision again only with the
  # mapped domains and service agreements it adds (#1672), and a later decision has another id. A
  # spec that names no decision is compared whole.
  defp available_before?(resource) do
    kept = get_in(resource, ["status", "lastAvailable"])
    spec = resource["spec"]

    case {kept, spec["deployment"]} do
      {%{"deployment" => decision}, decision} when is_binary(decision) -> true
      _other -> kept == spec
    end
  end

  @doc """
  The `Deployment` `manifest` made from `source`, marked with the generation of `resource` it was
  made for: with no replica when it is scaled to zero.
  """
  @spec mark(map(), map(), source()) :: map()
  def mark(manifest, resource, source) do
    manifest
    |> update_in(["metadata"], &Map.put(&1, "annotations", Map.get(&1, "annotations", %{})))
    |> put_in(["metadata", "annotations", @annotation], made_for(resource, source))
    |> then(&if(source == :scaled_to_zero, do: put_in(&1, ["spec", "replicas"], 0), else: &1))
  end

  @doc """
  What `deployment` and `pods`, the workload's pods, say. `deployment` is nil when there is none
  yet.
  """
  @spec observe(map() | nil, [map()]) :: observation()
  def observe(nil, _pods),
    do: %{made_from: nil, complete?: false, wanted: 0, image: nil, progressing: nil}

  def observe(%{} = deployment, pods) do
    spec = deployment["spec"] || %{}
    status = deployment["status"] || %{}
    wanted = spec["replicas"] || 1
    count = &(status[&1] || 0)

    complete? =
      observed?(deployment) and count.("updatedReplicas") == wanted and
        count.("replicas") == wanted and count.("availableReplicas") == wanted

    %{
      made_from: made_from(deployment),
      complete?: complete?,
      wanted: wanted,
      image: image(template_image(deployment), pods, wanted),
      # Before its controller has seen the template it was given, it speaks of the one before.
      progressing: if(observed?(deployment), do: progressing(deployment))
    }
  end

  @doc """
  `status`, the status the pass has built so far, with what `observation` says of `resource`
  applied from `source`. `now` is the time a changed condition gets.
  """
  @spec status(map(), map(), source(), observation(), String.t()) :: map()
  def status(status, resource, source, observation, now) do
    generation = generation(resource)
    current? = observation.made_from == made_for(resource, source)
    serving? = current? and observation.complete? and observation.wanted > 0

    {available, progressing} = conditions(resource, source, observation, current?, serving?)

    status
    |> put_condition(available, generation, now)
    |> put_condition(progressing, generation, now)
    |> put_or_delete("image", if(current?, do: observation.image))
    |> put_or_delete("deployment", resource["spec"]["deployment"])
    |> then(fn status ->
      if match?({"Available", "True", _, _}, available) and match?({:spec, _}, source),
        do:
          status
          |> Map.put("lastAvailable", resource["spec"])
          |> Map.put("lastAvailableFrom", observation.made_from),
        else: status
    end)
  end

  @doc """
  `status` with the generation of `resource` recorded as stalled, and the decision its spec carries
  (D-185).
  """
  @spec stall(map(), map()) :: map()
  def stall(status, resource) do
    status = Map.put(status, "stalled", generation(resource))

    case get_in(resource, ["spec", "deployment"]) do
      decision when is_binary(decision) -> Map.put(status, "stalledDeployment", decision)
      _none -> status
    end
  end

  defp conditions(_resource, {:spec, spec}, observation, current?, serving?) do
    available =
      cond do
        serving? and observation.image == digest(spec["image"]) ->
          {"Available", "True", "Available", "Every replica runs #{spec["image"]}."}

        current? ->
          {"Available", "False", "RollingOut", rolling(spec)}

        true ->
          {"Available", "False", "NotApplied", "The workload of this spec is being applied."}
      end

    progressing =
      case {current?, observation.progressing} do
        {true, {"True", reason}} ->
          {"Progressing", "True", reason, rolling(spec)}

        # A later rollout of a spec that was available, a restart, did not progress: it is not the
        # decision's stall, so nothing is put back, but it is not progressing either.
        {true, {"False", reason}} ->
          {"Progressing", "False", reason,
           "A later rollout of #{spec["image"]} did not progress; this decision was available " <>
             "before, so nothing is put back."}

        _other ->
          {"Progressing", "True", "Applying", rolling(spec)}
      end

    {available, progressing}
  end

  defp conditions(resource, {:restore, spec}, _observation, _current?, serving?) do
    available =
      if serving?,
        do: {"Available", "True", "Restored", "The previous spec serves, #{spec["image"]}."},
        else:
          {"Available", "False", "Restoring", "The previous spec, #{spec["image"]}, is put back."}

    {available, stalled(resource, "The previous spec, #{spec["image"]}, is put back.")}
  end

  defp conditions(resource, :scaled_to_zero, _observation, _current?, _serving?) do
    {{"Available", "False", "ScaledToZero", "No spec that was available can be put back."},
     stalled(resource, "No spec that was available can be put back, so it is scaled to zero.")}
  end

  defp stalled(resource, then) do
    {"Progressing", "False", @stalled,
     "The rollout of #{resource["spec"]["image"]} did not become ready in time. " <> then}
  end

  defp rolling(spec), do: "Rolling out #{spec["image"]}."

  defp put_condition(status, {type, value, reason, message}, generation, now) do
    condition = %{
      "type" => type,
      "status" => value,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => generation
    }

    Map.put(
      status,
      "conditions",
      Condition.put(Map.get(status, "conditions", []), condition, now)
    )
  end

  defp put_or_delete(status, key, nil), do: Map.delete(status, key)
  defp put_or_delete(status, key, value), do: Map.put(status, key, value)

  @doc """
  What a `Deployment` made for `resource` from `source` is marked with, which `observe/2` reports
  as `made_from`.
  """
  @spec made_for(map(), source()) :: String.t()
  def made_for(resource, {:spec, _spec}), do: Integer.to_string(generation(resource))
  def made_for(resource, _put_back), do: "#{generation(resource)}-restored"

  defp generation(resource), do: get_in(resource, ["metadata", "generation"]) || 0

  defp made_from(deployment), do: get_in(deployment, ["metadata", "annotations", @annotation])

  # Its controller has seen its latest template, so its status is about that template.
  defp observed?(deployment) do
    observed = get_in(deployment, ["status", "observedGeneration"]) || 0
    observed >= (get_in(deployment, ["metadata", "generation"]) || 0)
  end

  defp progressing(deployment) do
    case Enum.find(
           get_in(deployment, ["status", "conditions"]) || [],
           &(&1["type"] == "Progressing")
         ) do
      %{"status" => status, "reason" => reason} -> {status, reason}
      _none -> nil
    end
  end

  defp template_image(deployment) do
    containers = get_in(deployment, ["spec", "template", "spec", "containers"]) || []

    case Enum.find(containers, &(&1["name"] == "app")) do
      %{"image" => image} -> image
      _none -> nil
    end
  end

  # The digest the pods of the current template report, once as many serve as are wanted and
  # all report the same.
  defp image(nil, _pods, _wanted), do: nil

  defp image(template_image, pods, wanted) do
    digests =
      for pod <- pods,
          is_nil(get_in(pod, ["metadata", "deletionTimestamp"])),
          app = app_container(pod),
          app["image"] == template_image,
          status = app_status(pod),
          status["ready"] == true,
          digest = digest(status["imageID"]),
          do: digest

    case Enum.uniq(digests) do
      [digest] when length(digests) == wanted -> digest
      _none_or_several -> nil
    end
  end

  defp app_container(pod),
    do: Enum.find(get_in(pod, ["spec", "containers"]) || [], &(&1["name"] == "app"))

  defp app_status(pod),
    do: Enum.find(get_in(pod, ["status", "containerStatuses"]) || [], &(&1["name"] == "app"))

  defp digest(reference) when is_binary(reference) do
    case String.split(reference, "@") |> List.last() do
      "sha256:" <> hex = digest when byte_size(hex) == 64 ->
        # The definition's pattern for status.image, which refuses any other status write.
        if hex =~ ~r/\A[a-f0-9]{64}\z/, do: digest

      _other ->
        nil
    end
  end

  defp digest(_reference), do: nil
end
