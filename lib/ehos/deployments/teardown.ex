defmodule Ehos.Deployments.Teardown do
  @moduledoc false

  # An environment's teardown in the cluster (D-100, D-101): the deployment objects a removal
  # deletes once it commits (Ehos.EnvironmentLifecycle), and what the poller finishes that the
  # cluster has not caught up with, the objects and the resource bindings that kept their names
  # reserved. Its callers name Ehos.Deployments, where each function is documented.

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Ehos.Deployments.{Cluster, Deployment, Locks}
  alias Ehos.Repo
  alias Ehos.Resources.Binding

  # D-101: how long after a teardown a write of its deployment's object that passed its check
  # before the teardown committed has landed: a write is answered or abandoned within
  # `Ehos.Deployments.Cluster.timeout/0`, five seconds, and a minute leaves room for a slow node.
  @writes_landed_after 60

  @in_force Deployment.in_force()

  @spec settle_teardowns(%{String.t() => map()}, DateTime.t()) :: %{
          objects: [String.t()],
          bindings: non_neg_integer()
        }
  def settle_teardowns(objects, listed_at) when is_map(objects) do
    live = by_deployment(objects)

    torn_down =
      Repo.all(
        from d in Deployment,
          join: e in assoc(d, :environment),
          where: d.id in ^Map.values(live) and not is_nil(e.removed_at),
          select: d.id
      )
      |> MapSet.new()

    # D-188: and a preview's copy of a utility service no longer in force while the preview lives,
    # withdrawn, or superseded by one whose late write it outlived, whose object a newer copy may be
    # writing: each is deleted as `delete_withdrawn_objects/1` does, which keeps a name held. A
    # failed copy keeps its object, where the operator says why, as any failed deployment does.
    withdrawn =
      Repo.all(
        from d in Deployment,
          where:
            d.id in ^Map.values(live) and not is_nil(d.from_template_id) and
              d.state in [:withdrawn, :superseded]
      )

    left =
      for(
        {name, id} <- live,
        MapSet.member?(torn_down, id),
        Cluster.current().delete_deployment(name) == :ok,
        do: name
      ) ++
        for(
          copy <- withdrawn,
          # A removed preview's copy is a teardown's, deleted above.
          not MapSet.member?(torn_down, copy.id),
          copy_object_deleted(copy) == :deleted,
          do: copy.object
        )

    named =
      for {_name, object} <- objects,
          schema = get_in(object, ["spec", "data", "schema"]),
          do: schema

    {released, _} =
      Repo.delete_all(
        from b in Binding,
          join: e in assoc(b, :environment),
          where: e.removed_at <= ^DateTime.add(listed_at, -@writes_landed_after, :second),
          where: is_nil(b.schema) or b.schema not in ^named
      )

    %{objects: left, bindings: released}
  end

  # D-101: the objects not being deleted, each with the deployment its spec names: what a
  # teardown's objects are found by, never their names.
  defp by_deployment(objects) do
    for {name, object} <- objects,
        not is_map_key(object["metadata"] || %{}, "deletionTimestamp"),
        {:ok, id} <- [Ecto.UUID.cast(get_in(object, ["spec", "deployment"]))],
        into: %{},
        do: {name, id}
  end

  # D-100, D-101: once the teardown has committed, each object one of its deployments wrote is
  # deleted, whose finalizer drops its data: whatever that deployment's state, a failed one
  # included, which nothing else would delete. An object is found by the deployment its spec names,
  # never by its name: `<application>-<environment>` is another pair's too (app `a-b` in `c`, app
  # `a` in `b-c`), and that one's live object may hold the name now. One the cluster refuses, or a
  # listing that fails, is left to the poller's next pass (`settle_teardowns/2`); either way the
  # decision stands. Only a removed environment's: whoever calls it, a live one's data is kept.
  @spec delete_environment_objects(Ecto.UUID.t()) :: :ok
  def delete_environment_objects(id) do
    ids =
      MapSet.new(
        Repo.all(
          from d in Deployment,
            join: e in assoc(d, :environment),
            where: d.environment_id == ^id and not is_nil(e.removed_at),
            select: d.id
        )
      )

    _deleted =
      case MapSet.size(ids) > 0 && Cluster.current().deployment_objects() do
        false ->
          []

        {:ok, listed} ->
          for {object, deployment} <- by_deployment(listed),
              MapSet.member?(ids, deployment),
              do: deployment_object_deleted(object)

        {:error, reason} ->
          Logger.warning(
            "The deployment objects were not listed, and are on the next pass: " <>
              Ehos.Cluster.describe(reason)
          )
      end

    :ok
  end

  defp deployment_object_deleted(object) do
    case Cluster.current().delete_deployment(object) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "The deployment object #{object} was not deleted, and is on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )
    end
  end

  # D-188: once a preview's deployment that withdrew copies of utility services has committed, the
  # object each wrote. One the cluster refuses is left to the poller's next pass
  # (`settle_teardowns/2`).
  @spec delete_withdrawn_objects([Ecto.UUID.t()]) :: :ok
  def delete_withdrawn_objects([]), do: :ok

  def delete_withdrawn_objects(ids) do
    _deleted =
      for copy <-
            Repo.all(
              from d in Deployment,
                where: d.id in ^ids and d.state == :withdrawn and not is_nil(d.from_template_id)
            ),
          do: copy_object_deleted(copy)

    :ok
  end

  # The copy and a newer one of its service in that preview share the object's name, and the newer
  # one may be decided and written meanwhile. So, under the object's lock, which a copy's decision
  # and its writing take: nothing is deleted while a deployment in force holds the name, and the
  # object is read by its name and deleted only while its spec still names the copy withdrawn.
  defp copy_object_deleted(%Deployment{id: id, object: object}) do
    {:ok, deleted} =
      Repo.transact(fn ->
        _locked = Locks.locked(object)

        cond do
          Repo.exists?(from d in Deployment, where: d.object == ^object and d.state in @in_force) ->
            {:ok, :held}

          names_copy?(object, id) ->
            {:ok, copy_deleted(object)}

          true ->
            {:ok, :gone}
        end
      end)

    deleted
  end

  defp copy_deleted(object) do
    case Cluster.current().delete_deployment(object) do
      :ok ->
        :deleted

      {:error, reason} ->
        Logger.warning(
          "The deployment object #{object} was not deleted, and is on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )

        :later
    end
  end

  defp names_copy?(object, id) do
    case Cluster.current().deployment_spec(object) do
      {:ok, %{"deployment" => ^id}} ->
        true

      {:ok, _another} ->
        false

      {:error, :not_found} ->
        false

      {:error, reason} ->
        Logger.warning(
          "The deployment object #{object} was not read, and is on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )

        false
    end
  end

  @spec any_object_in(String.t()) :: {:ok, boolean()} | {:error, Ehos.Cluster.error()}
  def any_object_in(environment_name) do
    with {:ok, objects} <- Cluster.current().deployment_objects() do
      {:ok,
       Enum.any?(objects, fn {_name, object} ->
         object["spec"]["environment"] == environment_name
       end)}
    end
  end
end
