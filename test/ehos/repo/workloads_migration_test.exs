defmodule Ehos.Repo.WorkloadsMigrationTest do
  # Rolls D-81's migration back inside the test's transaction. The DDL locks the tables it touches
  # until the transaction ends, so no other test may run beside it.
  use Ehos.DataCase, async: false

  alias Ehos.Authority.Principal

  @moduletag evidence: "D-81"

  @version 20_261_008_000_003

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "a workload the audit record names stops the rollback, and the record is kept" do
    workload = Repo.insert!(%Principal{kind: :workload})

    Repo.query!(
      "INSERT INTO audit_events (id, action, outcome, reason, subject_id, details, via) " <>
        "VALUES ($1, 'role_binding.bind', 'refused', 'unknown_principal', $2, '{}', 'console')",
      [Ecto.UUID.dump!(Ecto.UUID.generate()), Ecto.UUID.dump!(workload.id)]
    )

    assert_raise Postgrex.Error, ~r/the audit record names a workload/, fn ->
      Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)
    end
  end
end
