defmodule Ehos.Audit.ChangesOutsideTest do
  # D-262: a change of rights that commits with no decision beside it is reported in the audit
  # record, and said in EHOS's own logs. The database reports as a transaction commits, and finds
  # the decision by the transaction, so these tests commit: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.Unboxed, only: [committed_person: 2, remove_on_exit: 1, run: 1]
  import ExUnit.CaptureLog

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Audit.ChangesOutside
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings

  @moduletag evidence: "D-262"

  @day :timer.hours(24)

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    people = remove_on_exit(fn _people -> :ok end)

    {administrator, person} =
      run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        {administrator, committed_person(people, person_fixture())}
      end)

    # The fixtures above are changes with no decision beside them.
    :ok = Ehos.Unboxed.forget_changes()
    %{administrator: administrator, person: person}
  end

  describe "the audit record" do
    test "reports a role binding written with raw SQL once, and says what it was", c do
      transaction(fn -> bind_by_hand(c.person) end)

      binding = run(fn -> Repo.get_by!(RoleBinding, principal_id: c.person.id) end)

      assert [%Event{via: :governance, outcome: :allowed, actor_id: nil} = report] = reports()

      assert Map.drop(report.details, ["change", "address"]) == %{
               "table" => "role_bindings",
               "operation" => "insert",
               "row" => binding.id,
               "columns" => ["id", "inserted_at", "principal_id", "role"],
               "values" => %{"principal_id" => c.person.id, "role" => "ehos.administrator"},
               "was" => %{},
               "database_role" => "ehos"
             }

      assert is_binary(report.details["address"])
    end

    test "reports none that EHOS decides, and the trace has it", c do
      run(fn ->
        assert {:ok, _binding} =
                 RoleBindings.bind(
                   Scope.for_person(c.administrator),
                   c.person.id,
                   "ehos.platform_operator",
                   :platform
                 )
      end)

      assert reports() == []
      assert traced() == [["role_bindings", "insert"]]
    end

    test "reports each change of a transaction", c do
      transaction(fn ->
        bind_by_hand(c.person)

        Repo.query!("UPDATE role_bindings SET role = 'ehos.log_reader' WHERE principal_id = $1", [
          dump(c.person)
        ])

        Repo.query!("DELETE FROM role_bindings WHERE principal_id = $1", [dump(c.person)])
      end)

      assert Enum.map(reports(), & &1.details["operation"]) == ["insert", "update", "delete"]
    end

    test "is not explained by a refusal, another transaction's decision or a forged report", c do
      transaction(fn ->
        decided("rights.change_outside", %{"change" => 1})
        decided("role_binding.bind", %{})
      end)

      transaction(fn ->
        bind_by_hand(c.person)
        Audit.refused(nil, "role_binding.bind", :missing_capability)
        decided("rights.change_outside", %{"change" => 1, "table" => "forged"})
      end)

      assert [_forged, _forged_beside, %Event{details: %{"table" => "role_bindings"}}] =
               Enum.sort_by(reports(), &(&1.details["table"] == "role_bindings"))

      run(fn ->
        Repo.transact(fn ->
          Repo.query!("SET LOCAL session_replication_role = replica")
          Repo.query!("DELETE FROM audit_events WHERE action = 'role_binding.bind'")
          {:ok, :removed}
        end)
      end)
    end

    test "reports a change whose constraints were asked for early", c do
      transaction(fn ->
        Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")
        bind_by_hand(c.person)
      end)

      assert [%Event{}] = reports()
    end

    test "has nothing of a change that was rolled back", c do
      run(fn ->
        Repo.transact(fn ->
          bind_by_hand(c.person)
          {:error, :rolled_back}
        end)
      end)

      assert reports() == []
      assert traced() == []
    end
  end

  describe "a pass" do
    test "logs each report once", c do
      transaction(fn -> bind_by_hand(c.person) end)
      [report] = reports()

      {mark, log} = pass(nil)

      assert log =~ ~s("insert" in "role_bindings")
      assert log =~ ~s(by the database role "ehos")
      assert log =~ report.id

      assert {_mark, ""} = pass(mark)
    end

    test "logs a report whose transaction was open during the pass before", c do
      holder =
        Ehos.Unboxed.hold(fn ->
          Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")
          bind_by_hand(c.person)
        end)

      {mark, before} = pass(nil)
      # Another transaction that ends meanwhile, which must not move the mark past the open one.
      transaction(fn -> Repo.query!("SELECT pg_current_xact_id()") end)
      {mark, meanwhile} = pass(mark)
      Ehos.Unboxed.commit(holder)
      {mark, later} = pass(mark)

      assert {before, meanwhile} == {"", ""}
      assert later =~ "role_bindings"
      assert {_mark, ""} = pass(mark)
    end

    test "that is the first looks back only so far", c do
      transaction(fn -> bind_by_hand(c.person) end)
      Process.sleep(5)

      assert {_mark, ""} = pass(nil, 1)
      assert {_mark, log} = pass(nil, @day)
      assert log =~ "role_bindings"
    end

    test "starts over on a database whose transactions have lower numbers", c do
      transaction(fn -> bind_by_hand(c.person) end)

      assert {_mark, log} = pass({9_000_000_000_000, MapSet.new()})
      assert log =~ "role_bindings"
    end

    test "logs at most 100 reports, and counts the rest" do
      transaction(fn ->
        for n <- 1..103, do: decided("rights.change_outside", %{"table" => "t#{n}"})
      end)

      {_mark, log} = pass(nil)

      assert length(String.split(log, "A right was changed outside EHOS")) - 1 == 100
      assert log =~ "3 more rights were changed outside EHOS"
    end

    test "lets a forged report start no line of its own" do
      transaction(fn ->
        decided("rights.change_outside", %{"table" => "x\n[error] forged", "row" => %{}})
      end)

      {_mark, log} = pass(nil)

      assert log =~ ~S("x\n[error] forged")
      refute log =~ "\n[error] forged"
    end
  end

  test "the process passes as it starts, and again every interval", c do
    transaction(fn -> bind_by_hand(c.person) end)

    # The process reads outside the sandbox, as in production.
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual) end)

    log =
      capture_log(fn ->
        pid = start_supervised!({ChangesOutside, name: :changes_outside_test, interval: 10})
        # Answered once the pass of the start is done.
        first = :sys.get_state(pid).mark
        assert {_oldest_open, _logged} = first

        transaction(fn ->
          Repo.query!("DELETE FROM role_bindings WHERE principal_id = $1", [dump(c.person)])
        end)

        assert eventually(fn -> elem(:sys.get_state(pid).mark, 0) > elem(first, 0) end)
        :ok = stop_supervised!(ChangesOutside)
      end)

    assert length(String.split(log, ~s("insert" in "role_bindings"))) == 2
    assert length(String.split(log, ~s("delete" in "role_bindings"))) == 2
  end

  defp eventually(check, tries \\ 200)
  defp eventually(_check, 0), do: false

  defp eventually(check, tries) do
    check.() or
      (
        Process.sleep(10)
        eventually(check, tries - 1)
      )
  end

  defp pass(mark, look_back \\ @day) do
    test = self()

    log =
      capture_log(fn ->
        send(test, {:mark, run(fn -> ChangesOutside.pass(mark, look_back) end)})
      end)

    assert_received {:mark, mark}
    {mark, log}
  end

  # As whoever holds the governance plane's password: its role, and one transaction that commits.
  defp transaction(fun) do
    run(fn ->
      {:ok, :committed} =
        Repo.transact(fn ->
          Repo.query!("SET LOCAL ROLE ehos_app")
          _ = fun.()
          {:ok, :committed}
        end)
    end)
  end

  defp bind_by_hand(person) do
    Repo.query!(
      "INSERT INTO role_bindings (id, principal_id, role, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, 'ehos.administrator', now())",
      [dump(person)]
    )
  end

  defp decided(action, details),
    do: Audit.allowed!(nil, action, details: details)

  defp dump(person), do: Ecto.UUID.dump!(person.id)

  defp reports do
    run(fn ->
      Repo.all(
        from e in Event,
          where: e.action == "rights.change_outside",
          order_by: fragment("(details->>'change')::bigint")
      )
    end)
  end

  defp traced do
    run(fn ->
      Repo.query!("SELECT table_name, operation FROM state_changes ORDER BY id").rows
    end)
  end
end
