defimpl Ehos.Audit.Actor, for: Any do
  def actor_id(_actor), do: nil
  def via(_actor), do: :console
  def details(_actor), do: %{}
end
