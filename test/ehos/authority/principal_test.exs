defmodule Ehos.Authority.PrincipalTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Authority.Principal

  @moduletag evidence: "D-37"

  test "a person is registered with a principal of kind person that shares their id" do
    person = unconfirmed_person_fixture()

    assert %Principal{kind: :person} = Repo.get!(Principal, person.id)
  end

  test "a registration that is refused leaves no principal behind" do
    existing = unconfirmed_person_fixture()
    principals = Repo.aggregate(Principal, :count)

    assert {:error, _changeset} = Accounts.register_person(%{email: existing.email})
    assert {:error, _changeset} = Accounts.register_person(%{email: "not an address"})

    assert Repo.aggregate(Principal, :count) == principals
  end

  test "a person without a principal is refused by the database" do
    assert_raise Ecto.ConstraintError, ~r/people_id_fkey/, fn ->
      Repo.insert!(%Person{id: Ecto.UUID.generate(), email: unique_person_email()})
    end
  end

  test "the database refuses a kind of principal it does not know" do
    assert_raise Postgrex.Error, ~r/kind_is_known/, fn ->
      Repo.query!(
        "INSERT INTO principals (id, kind, inserted_at) VALUES ($1, 'service', now())",
        [
          Ecto.UUID.dump!(Ecto.UUID.generate())
        ]
      )
    end
  end

  test "a principal that a person refers to cannot be deleted" do
    person = unconfirmed_person_fixture()

    assert_raise Ecto.ConstraintError, fn -> Repo.delete!(%Principal{id: person.id}) end
  end
end
