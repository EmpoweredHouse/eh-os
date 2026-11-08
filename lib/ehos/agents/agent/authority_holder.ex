defimpl Ehos.Authority.Holder, for: Ehos.Agents.Agent do
  use Boundary, classify_to: Ehos.Agents

  alias Ehos.Accounts.Person
  alias Ehos.Agents.Agent

  @spec id(Agent.t()) :: Ecto.UUID.t()
  def id(%Agent{id: id}), do: id

  @spec counting(Agent.t(), Ecto.Query.t()) :: Ecto.Query.t()
  # Each of an agent's role bindings counts; what its owner holds narrows them (D-47).
  def counting(%Agent{}, bindings), do: bindings

  @spec owner(Agent.t()) :: Person.t()
  def owner(%Agent{owner_id: owner_id}), do: %Person{id: owner_id}
end
