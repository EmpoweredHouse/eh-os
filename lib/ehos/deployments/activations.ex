defmodule Ehos.Deployments.Activations do
  @moduledoc false
  # D-EI: the activations of deployments in production environments that the domain feed is made
  # of (Ehos.DomainFeed). Its callers name Ehos.Deployments.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Deployments.Deployment
  alias Ehos.DomainFeed
  alias Ehos.Environments.Environment
  alias Ehos.{Landscape, Repo}

  # Inside the transaction that made `active` active, after the rows it superseded: a second
  # activation there waits on those rows for this transaction's commit, and records its own after
  # it, or finds itself superseded and records nothing.
  @spec activated(Deployment.t()) :: :inserted | :existing | :none
  def activated(%Deployment{} = active) do
    if production?(active.environment_id),
      do: DomainFeed.activate(activation(active, active.updated_at, false)),
      else: :none
  end

  @spec notify(:inserted | :existing | :none) :: :ok
  def notify(:inserted), do: DomainFeed.notify()
  def notify(_none), do: :ok

  # Each deployment active in a production environment that has no activation: one active before
  # the feed was, or activated by a node of an older release while an upgrade rolled. Its row is
  # taken first, so an activation superseding it meanwhile is waited for, and it is recorded only
  # while it is still active. Returns how many were recorded.
  @spec backfill() :: non_neg_integer()
  def backfill do
    active =
      Repo.all(
        from d in Deployment,
          join: e in assoc(d, :environment),
          where: d.state == :active and e.type == :production and is_nil(e.removed_at),
          select: d.id
      )

    recorded = DomainFeed.activated(active)

    backfilled =
      for id <- active, not MapSet.member?(recorded, id), backfilled(id) == :inserted, do: id

    :ok = notify(if backfilled == [], do: :none, else: :inserted)
    length(backfilled)
  end

  defp backfilled(id) do
    {:ok, backfilled} =
      Repo.transact(fn ->
        case Repo.one(from d in Deployment, where: d.id == ^id, lock: "FOR UPDATE") do
          %Deployment{state: :active} = active ->
            {:ok, DomainFeed.activate(activation(active, nil, true))}

          _moved ->
            {:ok, :none}
        end
      end)

    backfilled
  end

  defp activation(deployment, activated_at, backfilled) do
    %{
      deployment_id: deployment.id,
      application_id: deployment.application_id,
      environment_id: deployment.environment_id,
      image: deployment.image,
      graph: Landscape.carried?(deployment.id),
      activated_at: activated_at,
      backfilled: backfilled
    }
  end

  defp production?(environment_id),
    do:
      Repo.exists?(
        from e in Environment, where: e.id == ^environment_id and e.type == :production
      )
end
