defimpl Ehos.Audit.Actor, for: Atom do
  # nil: nobody signed in, by the console.
  @spec actor_id(atom()) :: nil
  def actor_id(_actor), do: nil

  @spec via(atom()) :: :console
  def via(_actor), do: :console

  @spec details(atom()) :: %{}
  def details(_actor), do: %{}
end
