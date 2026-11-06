defmodule Ehos.Deployments.PromotionWithdrawal do
  @moduledoc false

  # A candidate that is no longer active is no longer one, and its requested promotion is
  # withdrawn in the transaction that moved it (D-100, D-105). Its callers name Ehos.Deployments,
  # where the function is documented.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Deployments.Promotion
  alias Ehos.Repo

  @deploy "ehos.application.deploy"

  @spec withdraw_with_candidates([Ecto.UUID.t()], Scope.t() | nil) :: [Promotion.t()]
  def withdraw_with_candidates([], _scope), do: []

  def withdraw_with_candidates(candidate_ids, scope) do
    now = DateTime.utc_now()

    {_count, withdrawn} =
      Repo.update_all(
        from(p in Promotion,
          where: p.candidate_id in ^candidate_ids and p.state == :requested,
          select: p
        ),
        set: [
          state: :withdrawn,
          reason: "the candidate is no longer active",
          decided_at: now,
          updated_at: now
        ]
      )

    for promotion <- withdrawn do
      %Ehos.Audit.Event{} =
        Audit.allowed!(scope, "promotion.withdraw",
          capability: @deploy,
          scope: Promotion.scope(promotion),
          details: %{"promotion_id" => promotion.id, "reason" => promotion.reason}
        )
    end

    withdrawn
  end
end
