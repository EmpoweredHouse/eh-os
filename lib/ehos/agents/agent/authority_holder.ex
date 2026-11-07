defimpl Ehos.Authority.Holder, for: Ehos.Agents.Agent do
  use Boundary, classify_to: Ehos.Agents

  alias Ehos.Accounts.Person
  alias Ehos.Agents.Agent

  def id(%Agent{id: id}), do: id

  # Each of an agent's role bindings counts; what its owner holds narrows them (D-47).
  def counting(%Agent{}, bindings), do: bindings

  def owner(%Agent{owner_id: owner_id}), do: %Person{id: owner_id}
end
