defimpl Ehos.Audit.Actor, for: Atom do
  # nil: nobody signed in, by the console.
  def actor_id(_actor), do: nil
  def via(_actor), do: :console
  def details(_actor), do: %{}
end
