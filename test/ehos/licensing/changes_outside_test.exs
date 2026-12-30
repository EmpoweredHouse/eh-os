defmodule Ehos.Licensing.ChangesOutsideTest do
  # D-266: the database traces each change of the licenses, their revocations and the ends of
  # features, and reports one that commits with no decision beside it. Each write of them that EHOS
  # makes, with a person or with none, commits with its decision, so none is reported. The report
  # is written as a transaction commits, so these tests commit: see Ehos.Unboxed. What they commit
  # of the licensing tables is put back as it was when each test exits.
  use Ehos.DataCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Ehos.Unboxed, only: [committed_person: 2, forget_changes: 0, remove_on_exit: 1, run: 1]
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.ExampleFeature
  alias Ehos.Licensing

  alias Ehos.Licensing.{
    Answer,
    ClientImpl,
    ClientMock,
    Registration,
    ReleaseMock,
    Report,
    Store
  }

  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples

  @moduletag evidence: "D-266"
  # The fake server's refused statements are logged.
  @moduletag :capture_log

  @licensing ~w(licenses license_revocations licensing_feature_ends licensing_installation_key
    licensing_registration licensing_report licensing_version licensing_enterprise_request
    licensing_warning_mails licensing_warning_closes second_factor_cover second_factor_renewals)

  @traced ~w(licenses license_revocations licensing_feature_ends)
  @server Examples.server()
  @day 86_400
  @start 1_894_665_600

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    kept = run(fn -> Map.new(@licensing, &{&1, rows(&1)}) end)
    started = run(fn -> Repo.one!(from(e in Event, select: max(e.occurred_at))) end)
    on_exit(fn -> put_back(kept, started) end)
    :ok
  end

  describe "the license server's answer" do
    setup do
      stub(ReleaseMock, :keys, &FakeServer.keys/0)
      stub(ReleaseMock, :features, fn -> [] end)
      stub_with(ClientMock, ClientImpl)
      :ok
    end

    test "to a registration keeps its license with no report" do
      server = FakeServer.start(["01-device-authorization", "06-token-success"])
      t0 = FakeServer.example("01-device-authorization")["time"]
      opts = [plug: FakeServer.plug(server)]

      run(fn ->
        :ok = FakeServer.install_identity!()
        assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
      end)

      forget_changes()
      assert run(fn -> Registration.poll(@server, t0 + 60, opts) end) == {:done, :registered}

      assert {traced(), reports()} == {[{"licenses", "insert"}], []}
    end

    test "to a report keeps, drops and revokes licenses with no report" do
      registered = FakeServer.example("06-token-success")

      run(fn ->
        :ok = FakeServer.install_identity!()

        {:ok, _summary} =
          Repo.transact(fn ->
            :ok = Store.lock()

            {:ok,
             Answer.licenses(
               [registered["response"]["body"]["access_token"]],
               nil,
               registered["time"],
               true
             )}
          end)
      end)

      forget_changes()

      run(fn ->
        for name <- ["09-report-new-license", "10-report-revoked-license"] do
          server = FakeServer.start([name])
          now = FakeServer.example(name)["time"]

          assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) ==
                   {:sent, :ok}
        end
      end)

      assert {traced(), reports()} ==
               {[
                  {"licenses", "insert"},
                  {"license_revocations", "insert"},
                  {"licenses", "delete"}
                ], []}
    end
  end

  describe "a write of the installation's own" do
    setup do
      key = signing_key()
      stub(ReleaseMock, :keys, fn -> trusted([key]) end)
      stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
      mock_utc_now(@start)

      people = remove_on_exit(fn _people -> :ok end)

      admin =
        run(fn ->
          admin = committed_person(people, person_fixture())
          bind_role(admin, "ehos.administrator")
          admin
        end)

      forget_changes()
      %{key: key, admin: Scope.for_person(admin)}
    end

    test "an administrator's license, the release's revocation and an end by time raise no report",
         c do
      claims =
        run(fn ->
          sub = Licensing.identifier()
          assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(sub, @start)))
          claims = ee_claims(sub, @start, exp: @start + 10 * @day)
          assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
          claims
        end)

      mock_utc_now(@start + 20 * @day)

      run(fn ->
        {:ok, :ok} =
          Repo.transact(fn ->
            :ok = Store.lock_warnings()
            {:ok, Store.write_ends_by_time(@start + 20 * @day)}
          end)
      end)

      revoking = %{trusted([c.key]) | revoked_jtis: %{claims["jti"] => claims["exp"]}}
      run(fn -> :ok = Store.release_revocations(revoking) end)

      assert Enum.uniq(traced()) == [
               {"licenses", "insert"},
               {"licensing_feature_ends", "insert"},
               {"license_revocations", "insert"},
               {"licenses", "delete"}
             ]

      assert reports() == []
    end
  end

  describe "the end of the second factor's cover" do
    setup do
      stub(ReleaseMock, :keys, fn -> trusted([signing_key()]) end)
      stub(ReleaseMock, :features, fn -> [] end)
      :ok
    end

    test "written again as a node loads the licenses raises no report" do
      run(fn -> :ok = Store.sync_second_factor_cover() end)
      run(fn -> Repo.query!("UPDATE second_factor_cover SET covered_until = '2099-01-01'") end)
      forget_changes()

      run(fn -> :ok = Store.sync_second_factor_cover() end)

      assert {traced(["second_factor_cover"]), reports()} ==
               {[{"second_factor_cover", "update"}], []}
    end

    test "written first as a node loads the licenses raises no report" do
      run(fn -> Repo.query!("DELETE FROM second_factor_cover") end)
      forget_changes()

      run(fn -> :ok = Store.sync_second_factor_cover() end)

      assert {traced(["second_factor_cover"]), reports()} ==
               {[{"second_factor_cover", "insert"}], []}
    end

    test "loaded with nothing to change writes neither a trace nor a decision" do
      run(fn -> :ok = Store.sync_second_factor_cover() end)
      forget_changes()
      decisions = run(fn -> governance_decisions("license.second_factor_cover") end)

      run(fn -> :ok = Store.sync_second_factor_cover() end)

      assert {traced(["second_factor_cover"]), reports()} == {[], []}
      assert run(fn -> governance_decisions("license.second_factor_cover") end) == decisions
    end
  end

  defp traced(tables \\ @traced) do
    run(fn ->
      Repo.query!(
        "SELECT table_name, operation FROM state_changes WHERE table_name = ANY($1) ORDER BY id",
        [tables]
      ).rows
      |> Enum.map(&List.to_tuple/1)
    end)
  end

  defp reports do
    run(fn ->
      Repo.all(
        from(e in Event, where: e.action == "rights.change_outside", select: e.details["table"])
      )
    end)
  end

  defp rows(table),
    do: Repo.query!("SELECT coalesce(jsonb_agg(t), '[]') FROM #{table} t").rows |> hd() |> hd()

  # Every row the tests wrote goes, each table is given back the rows it held, and the decisions
  # the governance plane recorded meanwhile go, with what the database wrote of these changes.
  defp put_back(kept, started) do
    run(fn ->
      {:ok, :ok} =
        Repo.transact(fn ->
          _ = Repo.query!("SET LOCAL session_replication_role = replica")

          for table <- @licensing do
            _ = Repo.query!("DELETE FROM #{table}")

            _ =
              Repo.query!(
                "INSERT INTO #{table} SELECT * FROM jsonb_populate_recordset(NULL::#{table}, $1)",
                [kept[table]]
              )
          end

          _ =
            Repo.query!(
              "DELETE FROM audit_events WHERE via = 'governance' AND actor_id IS NULL " <>
                "AND ($1::timestamp IS NULL OR occurred_at > $1)",
              [started]
            )

          {:ok, :ok}
        end)
    end)

    forget_changes()
  end

  defp mock_utc_now(unix), do: stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(unix) end)
end
