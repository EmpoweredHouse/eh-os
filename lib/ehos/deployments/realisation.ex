defmodule Ehos.Deployments.Realisation do
  @moduledoc false

  # The cluster's side of Ehos.Deployments: writing a decided deployment's objects, and moving it
  # as the operator's status says (D-55, D-65). Its callers name Ehos.Deployments.

  alias Ehos.Deployments.{
    Activations,
    Calling,
    Cluster,
    Deployment,
    Granting,
    Locks,
    Reads,
    Serving
  }

  alias Ehos.{Repo, Resources}

  import Ecto.Query, only: [from: 2]

  require Logger

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()
  # #2477: the fields of what the governance plane adds to a decision that the oldest definition of
  # EhosDeployment it may meet does not have: the mapped domains (D-155), the service agreements
  # (D-175) and the grants' times (D-226).
  @newer ["domains", "calls", "callers", "granted"]

  # After the decision: the objects, then the state they leave the deployment in, under the
  # object's lock, so a deployment's objects are never written after a later one's. One a later
  # deployment was decided before is superseded, and its objects not written. The cluster's answer
  # is kept as the failure, as the operator's status will be (D-55). A deployment whose writer dies
  # before this stays pending, and the poller does it (D-65): whichever of the two takes the lock
  # second finds the deployment moved, and leaves it.
  @spec realised(Deployment.t()) ::
          {:ok, Deployment.t()} | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def realised(deployment) do
    case realised_once(deployment) do
      {:moved, result} ->
        :ok = broadcast([moved_by(result)])
        result

      {:already, moved} ->
        as_moved(moved)
    end
  end

  # Under the object's lock: `{:moved, result}` when this call moved the deployment, or
  # `{:already, deployment}` as another left it.
  defp realised_once(deployment) do
    {:ok, realised} =
      Repo.transact(fn ->
        _locked = Locks.locked(deployment.object)

        with %Deployment{state: :pending} = pending <- Repo.reload!(deployment),
             {:error, {:superseded, nil}} <- realise(pending) do
          {:ok, {:already, Repo.reload!(deployment)}}
        else
          %Deployment{} = moved -> {:ok, {:already, moved}}
          {:withdrawn, withdrawn} -> {:ok, {:already, withdrawn}}
          result -> {:ok, {:moved, result}}
        end
      end)

    realised
  end

  # A later deployment there that becomes active supersedes this one without its lock
  # (superseded_before/1), so that move may find it superseded already: nil. The other moves
  # cannot: no later deployment there can be decided while the lock is held, and none was.
  defp realise(deployment) do
    if later?(deployment) do
      {:error, {:superseded, moved(deployment, :pending, :superseded, nil)}}
    else
      written_and_moved(deployment)
    end
  end

  defp as_moved(%Deployment{state: :failed} = failed), do: {:error, {:cluster_refused, failed}}
  defp as_moved(%Deployment{state: :superseded} = gone), do: {:error, {:superseded, gone}}
  defp as_moved(deployment), do: {:ok, deployment}

  defp moved_by({:ok, deployment}), do: deployment
  defp moved_by({:error, {_reason, deployment}}), do: deployment

  defp later?(%Deployment{} = deployment) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^deployment.application_id and
            d.environment_id == ^deployment.environment_id and
            d.inserted_at > ^deployment.inserted_at
    )
  end

  defp written_and_moved(deployment) do
    case written(deployment) do
      :ok ->
        moved_unless_withdrawn(deployment, :activating, nil, &{:ok, &1})

      {:error, reason} ->
        failure = Ehos.Cluster.describe(reason)
        moved_unless_withdrawn(deployment, :failed, failure, &{:error, {:cluster_refused, &1}})
    end
  end

  # D-100: an environment's teardown withdraws a pending deployment without its object's lock, which
  # it could not take after the environment's row without deadlocking a deployment there. So the
  # move after the write may find it withdrawn: `{:withdrawn, deployment}`, which
  # `realised_once/1` answers as one another call moved, neither broadcast nor reported as this
  # call's move. Its object is deleted by `Ehos.Environments` after the teardown, or by the
  # poller's next pass.
  defp moved_unless_withdrawn(deployment, to, failure, answer) do
    case moved(deployment, :pending, to, failure) do
      nil -> withdrawn!(deployment)
      moved -> answer.(moved)
    end
  end

  defp withdrawn!(deployment) do
    case Repo.reload!(deployment) do
      %Deployment{state: :withdrawn} = withdrawn -> {:withdrawn, withdrawn}
      _other -> raise("#{deployment.id} was moved under its lock")
    end
  end

  # The column holds 1024 code points, as PostgreSQL counts them, and no NUL.
  @max_failure_length 1024

  # D-65: a move is made only from the state it was seen in, so of two nodes that see the same
  # status, or a writer and the poller, one moves the deployment, and the other gets nil.
  defp moved(deployment, from, to, failure) do
    query =
      from d in Deployment,
        where: d.id == ^deployment.id and d.state == ^from,
        select: d

    case Repo.update_all(query,
           set: [state: to, failure: failure && storable(failure), updated_at: DateTime.utc_now()]
         ) do
      {1, [moved]} -> moved
      {0, []} -> nil
    end
  end

  defp storable(text) do
    text = if String.valid?(text), do: text, else: inspect(text)

    text
    |> String.replace(<<0>>, "\uFFFD")
    |> String.codepoints()
    |> Enum.take(@max_failure_length)
    |> Enum.join()
  end

  # A write that timed out may have been made all the same: the object says whether it was. The
  # recorded spec is written with the mapped domains served there (D-155), what the service
  # agreements that hold there add (D-175), and since when each grant of its subscriptions is in
  # force (D-226), which the decision does not hold.
  defp written(%Deployment{} = deployment) do
    %{"application" => application, "environment" => environment} =
      spec =
      deployment.spec
      |> located()
      |> Serving.with_domains(deployment)
      |> Calling.with_calls(deployment)
      |> Granting.with_granted(deployment)

    with :ok <- Cluster.current().apply_application(application) do
      spec
      |> Cluster.current().apply_deployment()
      |> confirmed(Cluster.name(application, environment), spec)
    end
  end

  # D-196: a decision made before the place was recorded is written with the register's, so a
  # write never takes `location` away from an object that has one, which the definition refuses.
  defp located(%{"data" => %{"location" => _place}} = spec), do: spec
  defp located(%{"data" => %{} = data} = spec), do: Map.put(spec, "data", Resources.located(data))
  defp located(spec), do: spec

  defp confirmed({:error, :timeout} = timeout, name, spec) do
    if Cluster.current().deployment_spec(name) == {:ok, spec},
      do: :ok,
      else: timeout
  end

  defp confirmed(result, _name, _spec), do: result

  @spec subscribe({:application | :environment, Ecto.UUID.t()}) :: :ok | {:error, term()}
  def subscribe({kind, id}) when kind in [:application, :environment] and is_binary(id),
    do: Phoenix.PubSub.subscribe(Ehos.PubSub, topic(kind, id))

  defp topic(kind, id), do: "deployments:#{kind}:#{id}"

  defp broadcast(moved) do
    _sent =
      for %Deployment{} = deployment <- moved,
          topic <- [
            topic(:application, deployment.application_id),
            topic(:environment, deployment.environment_id)
          ] do
        Phoenix.PubSub.broadcast(Ehos.PubSub, topic, {Ehos.Deployments, :moved, deployment})
      end

    :ok
  end

  @spec reconcile(%{String.t() => map()}, keyword()) :: [Deployment.t()]
  def reconcile(objects, opts \\ []) when is_map(objects) do
    # The database's clock wrote a deployment's `inserted_at`, so it also says how long ago.
    now = Keyword.get_lazy(opts, :now, &Reads.database_now/0)
    pending_after = Keyword.fetch!(opts, :pending_after)
    # D-155: the mapped domains of every pair, read once for the pass; D-175: the service
    # agreements that hold, likewise.
    all_served = Serving.all_served()
    links = Calling.links()

    deployments =
      Repo.all(
        from d in Deployment,
          join: e in assoc(d, :environment),
          where: d.state in @in_force and is_nil(e.removed_at) and not is_nil(d.spec),
          order_by: [
            asc: d.environment_id,
            asc: d.application_id,
            desc: d.inserted_at,
            desc: d.id
          ]
      )

    # D-226: the grants' times, likewise.
    grants = Granting.grants(deployments)

    deployments
    |> Enum.chunk_by(&{&1.environment_id, &1.application_id})
    |> Enum.flat_map(&compared_pair(&1, objects, {all_served, links, grants}, now, pending_after))
  end

  # One application's deployments in one environment, the latest first. What one comparison
  # raises is logged, and the others are made all the same: what moved before it is broadcast.
  defp compared_pair([latest | _earlier] = deployments, objects, read, now, pending_after) do
    {all_served, links, grants} = read
    object = objects[latest.object]
    served = Map.get(all_served, {latest.application_id, latest.environment_id}, Serving.none())

    moved =
      for deployment <- deployments,
          moved <- guarded(latest, fn -> compared(deployment, object, now, pending_after) end),
          do: moved

    # Once one has moved, the one in force may be another: it is put right on the next pass.
    _put_right =
      if moved == [],
        do: guarded(latest, fn -> put_right(latest, object, {served, links, grants}) end)

    _kept = guarded(latest, fn -> kept_client_key(deployments, object) end)
    _observed = guarded(latest, fn -> observed(deployments, object, served) end)

    # One message for the pair, as soon as it has moved: a page reads it again whatever moved.
    :ok = broadcast(Enum.take(moved, 1))
    moved
  end

  defp guarded(deployment, compare) do
    compare.()
  rescue
    error ->
      Logger.error(
        "the deployments of #{deployment.object} could not be compared with it: " <>
          Exception.message(error)
      )

      []
  end

  # D-64, D-68: the client key belongs to the workload, one Secret per application and environment,
  # so what the operator reports, a key or none, is kept in the row of every deployment in force
  # there: the one a stalled rollout's restore keeps serving included, whose status names the
  # stalled one (D-65). Only a status about a deployment of this application and environment, in
  # any state, is taken: an object another's name collides with is never trusted for this client
  # (decisions refuse such a name, `object_taken`). Not a move: nothing is broadcast, and nothing
  # is written while every row holds the key already. A missing object changes nothing. Two nodes
  # passing at once may write an older key for one interval; the next pass puts it right.
  defp kept_client_key([latest | _] = deployments, object) do
    status = (object && object["status"]) || %{}
    about = status["deployment"]
    key = client_key(status["clientKey"])

    if is_binary(about) and Enum.any?(deployments, &(&1.client_key != key)) and
         ours?(deployments, latest, about) do
      ids = Enum.map(deployments, & &1.id)

      _ =
        Repo.update_all(
          from(d in Deployment,
            where: d.id in ^ids and fragment("? IS DISTINCT FROM ?", d.client_key, ^key)
          ),
          set: [client_key: key]
        )
    end

    :ok
  end

  # D-155: what the operator reports of the mapped domains moves mappings on, so it is taken only
  # from a status about a deployment of this application and environment, as the client key is.
  # Where nothing is served, nor kept, there is nothing to take, and nothing to ask.
  defp observed(_deployments, _object, %{domains: [], reported: [], available: []}), do: :ok

  defp observed([latest | _] = deployments, object, served) do
    about = get_in(object || %{}, ["status", "deployment"])

    if is_binary(about) and ours?(deployments, latest, about),
      do: Serving.observed(latest, object, served),
      else: :ok
  end

  defp ours?(deployments, latest, about) do
    Enum.any?(deployments, &(&1.id == about)) or
      (match?({:ok, _uuid}, Ecto.UUID.cast(about)) and
         Repo.exists?(
           from d in Deployment,
             where:
               d.id == ^about and d.application_id == ^latest.application_id and
                 d.environment_id == ^latest.environment_id
         ))
  end

  # D-68's public key, and nothing else of what the status holds: the CRD admits no other, and a
  # status written before it did is held to it here.
  @client_key_members ~w(alg crv kid kty use x)
  defp client_key(%{"kty" => "OKP", "crv" => "Ed25519", "alg" => "Ed25519", "use" => "sig"} = key) do
    key = Map.take(key, @client_key_members)

    if Enum.all?(~w(x kid), &(is_binary(key[&1]) and key[&1] =~ ~r/\A[A-Za-z0-9_-]{43}\z/)),
      do: key
  end

  defp client_key(_key), do: nil

  defp compared(%Deployment{state: :pending} = deployment, _object, now, pending_after) do
    if DateTime.diff(now, deployment.inserted_at, :millisecond) > pending_after,
      do: lost_writer(deployment),
      else: []
  end

  defp compared(%Deployment{state: :activating, id: id} = deployment, object, _now, _after) do
    status = (object && object["status"]) || %{}

    if status["deployment"] == id do
      progressing = condition(status, "Progressing")

      cond do
        # Only a stall the operator acts on, which it records (D-65, D-67). Progressing is False for
        # other reasons too: a ReplicaSet refused for a while by a quota, which Kubernetes retries,
        # or a restart of a spec that was available already, which nothing puts back.
        progressing["status"] == "False" and stalled?(object) ->
          failure = "#{progressing["reason"]}: #{progressing["message"]}"
          List.wrap(failed(deployment, failure))

        available?(status, deployment) ->
          activated(deployment)

        true ->
          []
      end
    else
      []
    end
  end

  defp compared(_active, _object, _now, _pending_after), do: []

  # Available now, running its digest; or available once: the operator keeps a spec once it is
  # available, so one that carries this decision ran, and a later rollout of the same decision, for
  # a service agreement, a switched mapped domain or a restart, that does not progress is not its
  # stall (#1688).
  defp available?(status, deployment) do
    (condition(status, "Available")["status"] == "True" and
       status["image"] == deployment.image_digest) or available_once?(status, deployment)
  end

  # Its decision and its image, as the Available clause asks two fields of the operator, so a kept
  # spec of the decision with another image, a mistake, does not activate it.
  defp available_once?(status, %Deployment{id: id, spec: spec}) do
    kept = status["lastAvailable"]

    is_map(kept) and kept["deployment"] == id and is_binary(kept["image"]) and
      kept["image"] == spec["image"]
  end

  defp condition(status, type) do
    Enum.find(List.wrap(status["conditions"]), %{}, &(is_map(&1) and &1["type"] == type))
  end

  # Under the object's lock, which a decision holds while it compares what is in force (D-214): a
  # failure puts an older deployment's assistant document back in force, so it waits for the
  # decision rather than moving it between the comparison and the commit. It takes no row, as
  # Locks says a taker of the object's lock alone may.
  defp failed(deployment, failure) do
    {:ok, failed} =
      Repo.transact(fn ->
        _locked = Locks.locked(deployment.object)
        {:ok, moved(deployment, :activating, :failed, failure)}
      end)

    failed
  end

  defp activated(deployment) do
    {:ok, {moved, activation}} =
      Repo.transact(fn ->
        case moved(deployment, :activating, :active, nil) do
          nil ->
            {:ok, {[], :none}}

          active ->
            :ok = data_ready(active)
            superseded = superseded_before(active)
            # D-105: a candidate superseded no longer is one, and its promotion is withdrawn.
            _withdrawn = Ehos.Deployments.withdraw_with_candidates(Enum.map(superseded, & &1.id))
            # D-EI: after the rows it superseded, whose locks put the activations in commit order.
            {:ok, {[active | superseded], Activations.activated(active)}}
        end
      end)

    :ok = Activations.notify(activation)
    moved
  end

  # D-170: a deployment that became active had its data ready, which its binding then records.
  defp data_ready(%Deployment{spec: %{"data" => %{"schema" => schema}}} = active),
    do: Ehos.Resources.data_ready(active.application_id, active.environment_id, schema)

  defp data_ready(%Deployment{}), do: :ok

  defp superseded_before(%Deployment{} = active) do
    {_count, superseded} =
      Repo.update_all(
        from(d in Deployment,
          where:
            d.application_id == ^active.application_id and
              d.environment_id == ^active.environment_id and d.state in @in_force and
              d.inserted_at < ^active.inserted_at,
          select: d
        ),
        set: [state: :superseded, updated_at: DateTime.utc_now()]
      )

    superseded
  end

  # The decision's own writer takes the same lock, and whichever is second finds it moved.
  defp lost_writer(deployment) do
    case realised_once(deployment) do
      {:moved, result} -> [moved_by(result)]
      {:already, _moved} -> []
    end
  end

  # A write that timed out may land after a later one's, and put the older spec back; or a write
  # that timed out, its deployment failed for it, may land after all. The one in force is written
  # again, under the object's lock, once it is still the one in force there. An object whose
  # current decision the operator recorded stalled is not written over with another: the operator
  # put the last available spec back, or scaled the workload to zero when that spec cannot be put
  # back, as one with other data cannot (D-65, D-67). The one in force is written again too when
  # its mapped domains are not those served there now (D-155), a mapping having moved on since it
  # was written, or when it does not carry the service agreements that hold there now (D-175), one
  # having been given or withdrawn since. D-185 (#1611): so is the stalled decision, with its own
  # spec, while the object still carries it: the operator keeps it stalled whatever its
  # generation, so a withdrawal reaches the rule admitting a utility service's callers. D-226: and
  # when it does not carry since when each grant of its subscriptions is in force, as an object
  # written before the governance plane kept the times. #2477: not when it lacks only fields of
  # what the governance plane last wrote there, which the cluster's definition drops.
  defp put_right(%Deployment{state: state} = deployment, %{} = object, wanted)
       when state in [:activating, :active] do
    with {target, still?} <- to_write(object, deployment),
         false <- carried(object, target, wanted) |> said(object),
         {:ok, {:error, reason}} <-
           Repo.transact(fn -> written_again(target, still?) end) do
      Logger.warning(
        "#{target.object} does not carry #{target.id}'s spec with its mapped domains, " <>
          "service agreements and grants' times, " <>
          "and it could not be written again: #{Ehos.Cluster.describe(reason)}"
      )
    else
      _put_right_or_left -> :ok
    end
  end

  defp put_right(_deployment, _object, _wanted), do: :ok

  # The deployment the object should carry, and what must still hold of it under the lock: the one
  # in force, or, on a stalled object, the decision it carries, never one decided before it (D-67,
  # D-185). A stall the operator recorded before it named the decision is left as it is until it
  # does: a write before then would move the generation past the only mark the operator has. A
  # stalled decision older than the one in force was written over that one late, after its own
  # write timed out, and the one in force is written again over it, as its writer meant. One no row
  # of this pair has is left as it is.
  defp to_write(object, deployment) do
    carried = get_in(object, ["spec", "deployment"])

    cond do
      not stalled?(object) -> {deployment, &in_force?/1}
      get_in(object, ["status", "stalledDeployment"]) != carried -> nil
      carried == deployment.id -> {deployment, &still_carried?/1}
      stalled = decided(deployment, carried) -> stalled_or_in_force(stalled, deployment)
      true -> nil
    end
  end

  defp stalled_or_in_force(stalled, in_force) do
    if DateTime.after?(in_force.inserted_at, stalled.inserted_at),
      do: {in_force, &in_force?/1},
      else: {stalled, &still_carried?/1}
  end

  defp decided(%Deployment{} = latest, id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        Repo.one(
          from d in Deployment,
            where:
              d.id == ^id and d.application_id == ^latest.application_id and
                d.environment_id == ^latest.environment_id
        )

      :error ->
        nil
    end
  end

  defp decided(_latest, _id), do: nil

  # Whether the object carries what `deployment` should: all of it, or all but fields a definition
  # of EhosDeployment from before them drops (`:dropped`).
  defp carried(object, deployment, {served, links, grants}) do
    spec = object["spec"] || %{}

    wanted =
      deployment.spec
      |> Serving.with_domains(deployment, served)
      |> Calling.with_calls(deployment, links)
      |> Granting.with_granted(deployment, grants, spec)

    cond do
      spec["deployment"] != deployment.id -> false
      Granting.stale?(grants, deployment) -> false
      Cluster.added(spec) == Cluster.added(wanted) -> true
      dropped?(object, wanted) -> {:dropped, Cluster.written(wanted)}
      true -> false
    end
  end

  # #2477: an object that lacks only fields an older definition does not have, of what the
  # governance plane last wrote there as its annotation says, is not written again: a definition
  # that drops them, as after a rollback of the chart, would drop them again.
  defp dropped?(object, wanted) do
    get_in(object, ["metadata", "annotations", Cluster.written_annotation()]) ==
      Cluster.written(wanted) and within?(Cluster.added(object["spec"]), Cluster.added(wanted))
  end

  # Whether `held` is `wanted` with only fields newer than the oldest definition left out.
  defp within?(held, wanted) when is_map(held) and is_map(wanted) do
    Enum.all?(Map.keys(wanted) -- Map.keys(held), &(&1 in @newer)) and
      Enum.all?(held, fn {key, value} -> within?(value, Map.get(wanted, key, :absent)) end)
  end

  defp within?(held, wanted) when is_list(held) and is_list(wanted),
    do: length(held) == length(wanted) and Enum.all?(Enum.zip_with(held, wanted, &within?/2))

  defp within?(held, wanted), do: held == wanted

  # What an object lacks is said once for each write: the mark of the last one said is erased once
  # the object carries all of it again.
  defp said({:dropped, written}, object) do
    name = get_in(object, ["metadata", "name"])

    if :persistent_term.get({__MODULE__, :dropped, name}, nil) != written do
      :persistent_term.put({__MODULE__, :dropped, name}, written)

      Logger.warning(
        "#{name} lacks fields of the spec the governance plane wrote, as when the cluster's " <>
          "definition of EhosDeployment does not have them: it is not written again. If the " <>
          "chart was rolled back, install the chart of this version."
      )
    end

    true
  end

  defp said(true, object) do
    name = get_in(object, ["metadata", "name"])

    if :persistent_term.get({__MODULE__, :dropped, name}, nil),
      do: :persistent_term.erase({__MODULE__, :dropped, name})

    true
  end

  defp said(false, _object), do: false

  # D-67: the operator records the generation whose rollout stalled, and acts on that one (D-65);
  # D-185: and on every later generation of the decision it records with it, which a write of the
  # same decision with other mapped domains or service agreements makes.
  defp stalled?(object) do
    generation = get_in(object, ["metadata", "generation"])
    decision = get_in(object, ["spec", "deployment"])
    status = object["status"] || %{}

    (generation != nil and status["stalled"] == generation) or
      (is_binary(decision) and status["stalledDeployment"] == decision)
  end

  # The service agreements are read again under the object's lock, not taken from the pass: one
  # withdrawn since the pass read them, and already written by another writer, is not put back.
  defp written_again(deployment, still?) do
    _locked = Locks.locked(deployment.object)

    case still?.(deployment) do
      true -> {:ok, written(deployment)}
      false -> {:ok, :ok}
      {:error, _reason} = unread -> {:ok, unread}
    end
  end

  # A stalled decision is written again only while its object still carries it: a later decision's
  # writer, which takes the same lock, may have written over it, and a later one that failed leaves
  # it there. An object that cannot be read is not written, and said so as a write that failed.
  defp still_carried?(%Deployment{id: id, object: object}) do
    case Cluster.current().deployment_spec(object) do
      {:ok, %{"deployment" => ^id}} -> true
      {:ok, _other} -> false
      {:error, _reason} = unread -> unread
    end
  end

  defp in_force?(%Deployment{} = deployment) do
    latest =
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^deployment.application_id and
              d.environment_id == ^deployment.environment_id and
              d.state in @in_force,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1,
          select: d.id
      )

    latest == deployment.id
  end
end
