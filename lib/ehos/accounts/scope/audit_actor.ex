defimpl Ehos.Audit.Actor, for: Ehos.Accounts.Scope do
  use Boundary, classify_to: Ehos.Accounts

  # D-81: a workload acts as itself, with no person.
  def actor_id(%{person: %{id: id}}), do: id
  def actor_id(%{workload: %{id: id}}), do: id
  # D-110: a deployment identity acts as itself; the person it acts for is in the row's details.
  def actor_id(%{deployment_identity: %{id: id}}), do: id
  def actor_id(_scope), do: nil

  def via(%{via: via}), do: via || :console

  # D-110: a deployment identity's row names the person it acted for.
  def details(%{deployment_identity: %{}, on_behalf_of: %{id: id}}), do: %{"on_behalf_of" => id}
  # D-112: a person's credential presented by a workload; the row names the workload beside them.
  def details(%{person: %{}, workload: %{id: id}}), do: %{"workload" => id}
  def details(_scope), do: %{}
end
