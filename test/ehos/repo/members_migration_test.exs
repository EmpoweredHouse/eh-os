defmodule Ehos.Repo.MembersMigrationTest do
  # D-131's migration, run again inside the test's transaction. It changes the record of migrations
  # and a compiler option, so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-131"

  @version 20_261_022_090_000
  @migration "priv/repo/migrations/20261022090000_bind_members_who_were_let_in.exs"

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  defp recorded(action, outcome, subject) do
    Repo.insert!(%Event{
      via: :api,
      action: action,
      outcome: outcome,
      reason: if(outcome == :refused, do: "beyond_rule"),
      subject_id: subject.id
    })
  end

  test "binds ehos.member to everyone let in, and to no one only a grant brought in, recorded" do
    invited = person_fixture()
    recorded("person.invite", :allowed, invited)

    granted = person_fixture()
    recorded("role_binding.grant", :allowed, granted)

    granted_then_invited = person_fixture()
    recorded("role_binding.grant", :allowed, granted_then_invited)
    recorded("person.invite", :allowed, granted_then_invited)

    # A grant refused brought nobody in.
    refused_grant = person_fixture()
    recorded("role_binding.grant", :refused, refused_grant)

    # Made before the record, or by a path that kept no row: as D-82 left them.
    unrecorded = person_fixture()

    already = person_fixture()
    {:bound, _} = Authority.bind_member(already)

    [{migration, _bytecode}] = Code.require_file(@migration)
    :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)
    :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    member? = fn person ->
      Repo.exists?(
        from b in RoleBinding,
          where:
            b.principal_id == ^person.id and b.role == "ehos.member" and is_nil(b.application_id)
      )
    end

    for person <- [invited, granted_then_invited, refused_grant, unrecorded, already],
        do: assert(member?.(person))

    refute member?.(granted)
    refute Authority.console?(granted)

    assert 1 ==
             Repo.aggregate(
               from(b in RoleBinding, where: b.principal_id == ^already.id),
               :count
             )

    rows = Repo.all(from e in Event, where: e.action == "role_binding.bind")
    assert length(rows) == 4

    for row <- rows do
      assert %{via: :release, outcome: :allowed, actor_id: nil} = row
      assert %{"role" => "ehos.member", "because" => "let_in", "binding_id" => id} = row.details
      assert Repo.get!(RoleBinding, id).principal_id == row.subject_id
    end
  end
end
