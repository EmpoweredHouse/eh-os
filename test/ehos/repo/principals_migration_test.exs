defmodule Ehos.Repo.PrincipalsMigrationTest do
  # Rolls migrations back to before this one and forward again, inside the test's transaction.
  # The DDL locks the tables it touches until the transaction ends, so no other test may run beside
  # it.
  use Ehos.DataCase, async: false

  alias Ehos.Accounts
  alias Ehos.Accounts.PersonToken

  @moduletag evidence: "D-37"

  @version 20_260_924_170_000

  # Each run loads the migration's file again, which redefines its module.
  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "people invited before principals existed get one with their own id, and still sign in" do
    migrate(:down)

    id = Ecto.UUID.generate()

    Repo.query!(
      "INSERT INTO people (id, email, inserted_at, updated_at) VALUES ($1, 'ada@example.com', now(), now())",
      [Ecto.UUID.dump!(id)]
    )

    migrate(:up)

    assert %{rows: [["person"]]} =
             Repo.query!("SELECT kind FROM principals WHERE id = $1", [Ecto.UUID.dump!(id)])

    person = Accounts.get_person_by_email("ada@example.com")
    assert person.id == id
    {encoded, token} = PersonToken.build_email_token(person, "login")
    Repo.insert!(token)
    assert {:ok, {%{id: ^id}, _}} = Accounts.login_person_by_magic_link(encoded)
  end

  defp migrate(:down) do
    Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)
  end

  # Every migration, not only this one: the schemas the test then uses match the latest.
  defp migrate(:up) do
    Ecto.Migrator.run(Repo, :up, all: true, log: false, migration_lock: false)
  end
end
