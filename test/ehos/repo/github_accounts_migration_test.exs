defmodule Ehos.Repo.GitHubAccountsMigrationTest do
  # D-222's migration of D-110's links and claims, run again inside the test's transaction. It
  # changes the record of migrations and a compiler option, and its DDL locks the table until the
  # transaction ends, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities.GitHubAccount

  @moduletag evidence: "D-222"

  @version 20_261_211_134_446
  @migration "priv/repo/migrations/20261211134446_rebuild_github_accounts_as_links_proved.exs"

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "withdraws each waiting claim, recorded once, and keeps each confirmed link as proved by a claim" do
    administrator = person_fixture()
    grace = person_fixture()
    ada = person_fixture()
    [migration] = migration()
    :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)

    claimed_at = ~U[2026-11-02 09:00:00Z]
    confirmed_at = ~U[2026-11-03 10:00:00Z]
    removed_at = ~U[2026-11-04 11:00:00Z]

    waiting = insert_claim(grace, 7001, "grace-gh", claimed_at)
    withdrawn_before = insert_claim(grace, 7002, "grace-old", claimed_at, removed_at: removed_at)

    linked =
      insert_claim(ada, 7003, "ada-gh", claimed_at,
        confirmed_at: confirmed_at,
        confirmed_by_id: administrator.id
      )

    removed_link =
      insert_claim(ada, 7004, "ada-old", claimed_at,
        confirmed_at: confirmed_at,
        confirmed_by_id: administrator.id,
        removed_at: removed_at
      )

    :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert Repo.get(GitHubAccount, waiting) == nil
    assert Repo.get(GitHubAccount, withdrawn_before) == nil

    assert %GitHubAccount{
             person_id: ada_id,
             github_id: 7003,
             login: "ada-gh",
             linked_at: ^confirmed_at,
             proof: :run_claim,
             removed_at: nil
           } = Repo.get!(GitHubAccount, linked)

    assert ada_id == ada.id

    assert %GitHubAccount{linked_at: ^confirmed_at, proof: :run_claim, removed_at: ^removed_at} =
             Repo.get!(GitHubAccount, removed_link)

    assert [%Event{} = event] =
             Repo.all(from e in Event, where: e.action == "github_account.withdraw")

    assert {event.via, event.outcome, event.actor_id, event.capability, event.reason} ==
             {:governance, :allowed, nil, nil, nil}

    assert event.subject_id == grace.id

    assert event.details == %{
             "account" => waiting,
             "github_id" => 7001,
             "login" => "grace-gh",
             "claimed_at" => "2026-11-02T09:00:00Z"
           }
  end

  test "a GitHub id holds one link not removed, whatever proved it" do
    grace = person_fixture()
    ada = person_fixture()
    now = DateTime.utc_now(:second)

    Repo.insert!(%GitHubAccount{
      person_id: grace.id,
      github_id: 7101,
      login: "shared-gh",
      linked_at: now,
      proof: :run_claim
    })

    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert!(%GitHubAccount{
        person_id: ada.id,
        github_id: 7101,
        login: "shared-gh",
        linked_at: now,
        proof: :github_sign_in
      })
    end
  end

  # The migration's module, loaded from its file, whatever came after it.
  defp migration do
    @migration |> Code.require_file() |> Enum.map(fn {module, _bytecode} -> module end)
  end

  # A row as D-110's schema had it, which the test's schema no longer names.
  defp insert_claim(person, github_id, login, claimed_at, opts \\ []) do
    id = Ecto.UUID.generate()
    confirmed_by = opts[:confirmed_by_id] && Ecto.UUID.dump!(opts[:confirmed_by_id])

    Repo.query!(
      """
      INSERT INTO github_accounts
        (id, person_id, github_id, login, claimed_at, confirmed_at, confirmed_by_id, removed_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
      """,
      [
        Ecto.UUID.dump!(id),
        Ecto.UUID.dump!(person.id),
        github_id,
        login,
        naive(claimed_at),
        naive(opts[:confirmed_at]),
        confirmed_by,
        naive(opts[:removed_at])
      ]
    )

    id
  end

  defp naive(nil), do: nil
  defp naive(at), do: DateTime.to_naive(at)
end
