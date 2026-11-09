defimpl Ehos.Authority.Holder, for: Ehos.Accounts.Person do
  use Boundary, classify_to: Ehos.Accounts

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Person

  @spec id(Person.t()) :: Ecto.UUID.t()
  def id(%Person{id: id}), do: id

  @spec counting(Person.t(), Ecto.Query.t()) :: Ecto.Query.t()
  # A disabled person's role bindings stay, and count again once they are enabled.
  def counting(%Person{}, bindings) do
    from b in bindings,
      left_join: p in Person,
      on: p.id == b.principal_id,
      where: is_nil(p.disabled_at)
  end

  @spec owner(Person.t()) :: nil
  def owner(%Person{}), do: nil
end
