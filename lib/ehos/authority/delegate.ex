defprotocol Ehos.Authority.Delegate do
  @moduledoc """
  A principal that holds no role and acts for a person in one application: a deployment identity
  (D-110).

  `Ehos.Authority` keeps the rules of what a delegate may do, and asks the delegate's context the
  facts they rest on: its application, the person it acts for, and the environments it reaches.
  """

  @doc "The id of the one application the delegate acts in."
  @spec application_id(t()) :: Ecto.UUID.t()
  def application_id(delegate)

  @doc """
  The person the delegate acts for, or `nil` when it acts for nobody: it is then allowed nothing.
  """
  @spec acts_for(t()) :: Ehos.Authority.Holder.t() | nil
  def acts_for(delegate)

  @doc """
  The ids of the environments the delegate reaches: the ephemeral environments of its application
  that are not removed, or the one of them it is pinned to by name (D-121).
  """
  @spec environment_ids(t()) :: [Ecto.UUID.t()]
  def environment_ids(delegate)

  @doc """
  Whether the delegate reaches the environment `environment_id`, as `environment_ids/1` would name
  it, asked of that one environment.
  """
  @spec reaches?(t(), Ecto.UUID.t()) :: boolean()
  def reaches?(delegate, environment_id)
end
