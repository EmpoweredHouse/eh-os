defprotocol Ehos.Audit.Actor do
  @moduledoc """
  Who a decision is the act of, as the audit record keeps it: the principal it names as the actor,
  the way the request came (`via`) and what the row says beside them, such as the person a
  deployment identity acts for (D-110) or the workload presenting a person's credential (D-112).
  `Ehos.Accounts.Scope` implements it, and nil is nobody, by the console; anything else is a
  mistake, which raises rather than record a row with no actor.
  """

  @doc "The id of the principal the row names as its actor, or nil."
  @spec actor_id(t()) :: Ecto.UUID.t() | nil
  def actor_id(actor)

  @doc "How the request came: `:console`, `:api` or `:release`."
  @spec via(t()) :: atom()
  def via(actor)

  @doc "What the row's details name beside the actor: empty, or one principal's id by its role."
  @spec details(t()) :: %{optional(String.t()) => Ecto.UUID.t()}
  def details(actor)
end
