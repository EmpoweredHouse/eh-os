defimpl Ehos.Authority.Holder, for: Ehos.Accounts.Person do
  use Boundary, classify_to: Ehos.Accounts

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Person

  def id(%Person{id: id}), do: id

  # A disabled person's role bindings stay, and count again once they are enabled.
  def counting(%Person{}, bindings) do
    from b in bindings,
      left_join: p in Person,
      on: p.id == b.principal_id,
      where: is_nil(p.disabled_at)
  end

  def owner(%Person{}), do: nil
end
