defmodule Ehos.Deployments.Teardown do
  @moduledoc false

  # What the poller finishes of an environment's teardown that the cluster has not caught up with
  # (D-100, D-101): the deployment objects of removed environments, and the resource bindings that
  # kept their names reserved. Its callers name Ehos.Deployments, where each function is
  # documented.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Deployments.{Cluster, Deployment}
  alias Ehos.Repo
  alias Ehos.Resources.Binding

  # D-101: how long after a teardown a write of its deployment's object that passed its check
  # before the teardown committed has landed: a write is answered or abandoned within
  # `Ehos.Deployments.Cluster.timeout/0`, five seconds, and a minute leaves room for a slow node.
  @writes_landed_after 60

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

    left =
      for {name, id} <- live,
          MapSet.member?(torn_down, id),
          Cluster.current().delete_deployment(name) == :ok,
          do: name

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

  @spec by_deployment(%{String.t() => map()}) :: %{String.t() => Ecto.UUID.t()}
  def by_deployment(objects) do
    for {name, object} <- objects,
        not is_map_key(object["metadata"] || %{}, "deletionTimestamp"),
        {:ok, id} <- [Ecto.UUID.cast(get_in(object, ["spec", "deployment"]))],
        into: %{},
        do: {name, id}
  end
end
