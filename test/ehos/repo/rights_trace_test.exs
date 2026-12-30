defmodule Ehos.Repo.RightsTraceTest do
  # D-266: the database writes down each change of a table that holds rights. Each test is one
  # transaction that is rolled back, so the report due at commit is asked for with SET CONSTRAINTS;
  # Ehos.Audit.ChangesOutsideTest commits. A test of one table drops that table's constraints, whose
  # lock would stop another test, so none runs beside these.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  @moduletag evidence: "D-266"

  @every ~w(insert update delete)

  @create_state_changes "priv/repo/migrations/20261228000322_create_state_changes.exs"

  # Each table that holds rights: what is traced, the columns whose change alone is not, and those
  # of them that are once emptied. A column added later is traced unless it is named here.
  @rights %{
    "role_bindings" => {@every, [], []},
    "versions_in_force" => {@every, [], []},
    "manifest_versions" => {@every, [], []},
    # What the governance plane sets as it writes a deployment and watches it, with no decision. A
    # state that brings one that ended back in force has a trigger of its own.
    "deployments" => {~w(insert update), ~w(state failure client_key updated_at), []},
    # When its template's role bindings were given, and what it may use, never who may do what.
    "environments" =>
      {~w(update), ~w(template_role_bindings_at quota limits seed_profile updated_at), []},
    # A new row of these four holds no right until another names it; one that is named does.
    "principals" => {~w(update), [], []},
    "workloads" => {~w(update delete), [], []},
    "applications" => {~w(update), [], []},
    "environment_templates" => {~w(update), [], []},
    "agents" => {@every, [], []},
    "deployment_identities" => {@every, [], []},
    "github_accounts" => {@every, [], []},
    "people_agreements" => {@every, [], []},
    "service_agreements" => {@every, [], []},
    "mail_agreements" => {@every, [], []},
    "sign_in_agreements" => {@every, [], []},
    "assistant_clients" => {@every, [], []},
    "environment_template_role_entries" => {@every, [], []},
    "environment_template_people_agreements" => {@every, [], []},
    "environment_template_service_entries" => {@every, [], []},
    # What a sign-in sets, and what the person is called.
    "people" => {@every, ~w(name confirmed_at terminals_signed_out_at updated_at), []},
    "person_email_changes" => {~w(insert update), [], []},
    # What each use of a factor sets, and what it is called.
    "second_factors" =>
      {@every,
       ~w(name totp_last_step passkey_sign_count passkey_aaguid passkey_transports updated_at),
       []},
    "second_factor_recovery_codes" => {~w(insert update), ~w(used_at), ~w(used_at)},
    "second_factor_requirement" => {@every, [], []},
    # Whom the requirement covers after an Enterprise license ends: when the cover ends, and the
    # day kept for that end. A new row keeps no day.
    "second_factor_cover" => {@every, ~w(updated_at), []},
    # A renewal gives the people it newly covers 7 days. When they were mailed grants nothing.
    "second_factor_renewals" => {@every, ~w(mailed_at), []},
    # Since D-257 was amended, the end of the Enterprise license that names the required second
    # factor decides whom it covers, and these say when that is.
    "licenses" => {@every, [], []},
    "license_revocations" => {@every, [], []},
    "licensing_feature_ends" => {@every, [], []}
  }

  @sessions "a forged one is a forged sign-in, whose decisions are recorded under the wrong name"
  @no_right "it changes no one's rights, though a change can do harm"
  @kept "what EHOS keeps of what was built, deployed or sent, which grants nothing"
  @bounds "it counts or bounds attempts, and grants nothing"
  @licensing "it says what the license allows the installation, not what a person may do"
  @state "it is what EHOS saw or did last, read again or made again"

  # Every other table, and why a change of it by hand gives and takes no right that lasts.
  @no_rights %{
    "people_tokens" => @sessions,
    "sign_in_codes" => @sessions,
    "sign_in_refresh_tokens" => @sessions,
    "sign_in_client_assertions" => @sessions,
    "sign_in_ended_sessions" => @sessions,
    "sign_in_revoked_families" => @sessions,
    "person_mailbox_codes" => @sessions,
    "github_link_attempts" => @sessions,
    "passkey_challenges" => @sessions,
    "data_sessions" => @sessions,
    "data_session_tunnels" => @state,
    "data_gateway_replicas" => @state,
    "subscription_grants" =>
      "since when a subscription holds: which there are comes from the version in force",
    "resources" => @no_right,
    "promotions" => @no_right,
    "resource_bindings" => @no_right,
    "environment_template_bindings" => @no_right,
    "secrets" => @no_right,
    "secret_versions" => @no_right,
    "secret_deletions" => @no_right,
    "domain_mappings" => @no_right,
    "parked_requests" => @no_right,
    "application_builds" => @kept,
    "assistant_documents" => @kept,
    "build_graph_documents" => @kept,
    "deployment_graph_documents" => @kept,
    "deployment_graph_parts" => @kept,
    "graph_documents" => @kept,
    "graph_document_names" => @kept,
    "mail_idempotency_keys" => @kept,
    "second_factor_wrong_codes" => @bounds,
    "second_factor_notices" => @state,
    "served_domains" => @state,
    "installation_domain_checks" => @state,
    "installed_versions" => @state,
    "governance_servers" => @state,
    "alert_notices" => @state,
    "role_changes_notices" => @state,
    "licensing_enterprise_request" => @licensing,
    "licensing_installation_key" => @licensing,
    "licensing_registration" => @licensing,
    "licensing_report" => @licensing,
    "licensing_version" => @licensing,
    "licensing_warning_closes" => @licensing,
    "licensing_warning_mails" => @licensing,
    "audit_events" => "the audit record itself, which the runtime role only adds to",
    "state_changes" => "the trace itself, which the runtime role only reads",
    "schema_migrations" => "which migrations ran, which the runtime role only reads"
  }

  test "every table is named as one that holds rights or one that does not" do
    tables =
      column("SELECT tablename::text FROM pg_tables WHERE schemaname = 'public' ORDER BY 1")

    named = Enum.sort(Map.keys(@rights) ++ Map.keys(@no_rights))

    assert tables -- named == [],
           "say whether a change of these by hand gives a right that lasts, and trace it if so (D-266)"

    assert named -- tables == []
    assert named == Enum.uniq(named)
  end

  test "each table that holds rights has the trigger for it, and no other table has one" do
    assert triggers() == @rights
  end

  test "each column a trigger names is one of its table" do
    for {table, arguments} <- arguments(),
        name <- Enum.flat_map(arguments, &String.split/1) do
      assert name in columns(table), "#{table} has no column #{name}, which its trigger names"
    end
  end

  test "no trigger keeps the value of a secret, a key, a hash, a token or an email address" do
    for {table, [_untraced, _emptied, kept, _key]} <- arguments(), name <- String.split(kept) do
      refute name =~
               ~r/email|password\z|secret|token|hash|key|handle|credential|totp|canonical|spec/,
             "#{table}'s trigger keeps #{name}"

      refute type(table, name) in ["bytea", "citext"], "#{table}'s trigger keeps #{name}"
    end
  end

  # A row made by hand, past every check that is EHOS's or the database's, and each of its columns
  # changed alone.
  for {table, {operations, untraced, _emptied}} <- @rights do
    test "a change of #{table} with no decision beside it is traced and reported" do
      table = unquote(table)
      operations = unquote(operations)
      without_constraints(table)
      without_other_triggers(table)
      set_by_hand = columns(table)

      Repo.query!("INSERT INTO #{table} #{any_row(table)}")
      for name <- set_by_hand, do: Repo.query!("UPDATE #{table} SET #{changed(table, name)}")
      Repo.query!("DELETE FROM #{table}")

      whole = Enum.sort(columns(table))
      each = for name <- set_by_hand -- unquote(untraced), do: ["update", [name]]

      expected =
        Enum.filter(
          [["insert", whole]] ++ each ++ [["delete", whole]],
          fn [operation, _columns] -> operation in operations end
        )

      assert Enum.map(traces(table), &Enum.take(&1, 2)) == expected
      assert reported(table) == Enum.map(expected, &hd/1)
    end
  end

  # A table whose lock was not given in time stops the migration that makes the triggers, which is
  # then not recorded: a rollback begins with the one before it.
  test "the trace is rolled back while some of its triggers are there" do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
    [{migration, _bytecode}] = Code.compile_file(@create_state_changes)
    Repo.query!("DROP TRIGGER trace_change_of_rights ON second_factor_requirement")

    :ok =
      Ecto.Migrator.down(Repo, 20_261_228_000_322, migration, log: false, migration_lock: false)

    assert triggers_by_name() == []
    person = person_fixture()

    assert Repo.query!("UPDATE people SET disabled_at = now() WHERE id = $1", [
             Ecto.UUID.dump!(person.id)
           ]).num_rows == 1
  end

  test "a person given another's id, and so another's roles, is traced with both ids" do
    [administrator, intruder] = [person_fixture(), person_fixture()]
    spare = Ecto.UUID.generate()
    Repo.query!("DELETE FROM people_tokens")
    as_runtime_role()

    Repo.query!("INSERT INTO principals (id, kind, inserted_at) VALUES ($1, 'person', now())", [
      Ecto.UUID.dump!(spare)
    ])

    for {from, to} <- [{administrator.id, spare}, {intruder.id, administrator.id}] do
      Repo.query!("UPDATE people SET id = $2 WHERE id = $1", [
        Ecto.UUID.dump!(from),
        Ecto.UUID.dump!(to)
      ])
    end

    assert [["update", ["id"], _, %{"id" => was_the_administrators}], ["update", ["id"], _, was]] =
             Enum.filter(traces("people"), &(hd(&1) == "update"))

    assert was_the_administrators == administrator.id
    assert was == %{"id" => intruder.id}
    assert Enum.count(reported("people"), &(&1 == "update")) == 2
  end

  test "a workload is given no id of a person, whose roles it would take" do
    person = person_fixture()
    without_constraints("workloads")

    assert refused(
             "INSERT INTO workloads (id, application_id, environment_id, inserted_at) " <>
               "VALUES ('#{person.id}', gen_random_uuid(), gen_random_uuid(), now())"
           ) == :check_violation
  end

  test "a row with no id is named by the columns of its key" do
    Repo.query!(
      "INSERT INTO license_revocations (kind, value, exp, inserted_at) VALUES ('kid', 'k-1', NULL, now())"
    )

    Repo.query!("INSERT INTO licensing_feature_ends (name, ended_at) VALUES ('sso', 1)")

    assert column(
             "SELECT table_name || ' ' || row_id FROM state_changes " <>
               "WHERE table_name IN ('license_revocations', 'licensing_feature_ends') ORDER BY id"
           ) == ["license_revocations kid/k-1", "licensing_feature_ends sso"]

    # When a revocation was stored is when the license it revokes ended.
    Repo.query!("UPDATE license_revocations SET inserted_at = '2026-12-01 09:00:00'")

    assert [_insert, ["update", ["inserted_at"], %{"inserted_at" => _now}, was]] =
             traces("license_revocations")

    assert Map.keys(was) == ["inserted_at"]
  end

  test "a new cover of the second factor keeps no day, which only a traced change sets" do
    insert = "INSERT INTO second_factor_cover (covered_until, inserted_at, updated_at, "

    for {column, value} <- [{"day_at_end", "'2026-12-28'"}, {"day_kept_for", "now()"}] do
      assert refused(insert <> "#{column}) VALUES (now(), now(), now(), #{value})") ==
               :check_violation
    end

    Repo.query!(insert <> "day_at_end) VALUES ('2026-12-30 09:00:00', now(), now(), NULL)")
    Repo.query!("UPDATE second_factor_cover SET day_at_end = '2026-12-28', day_kept_for = now()")
    Repo.query!("UPDATE second_factor_cover SET covered_until = '2026-12-31 09:00:00'")

    assert [
             ["insert", _columns, %{"covered_until" => "2026-12-30T09:00:00"}, %{}],
             ["update", ["day_at_end", "day_kept_for"], _kept, _was],
             ["update", ["covered_until"], %{"covered_until" => "2026-12-31T09:00:00"}, was]
           ] = traces("second_factor_cover")

    assert was == %{"covered_until" => "2026-12-30T09:00:00"}
  end

  test "a deployment that ended is traced when it is brought back in force, and not as EHOS moves one" do
    without_constraints("deployments")
    Repo.query!("INSERT INTO deployments #{any_row("deployments")}")

    for state <- ~w(pending activating active superseded),
        do: Repo.query!("UPDATE deployments SET state = $1", [state])

    assert Enum.map(traces("deployments"), &hd/1) == ["insert"]

    for state <- ~w(pending failed activating withdrawn active),
        do: Repo.query!("UPDATE deployments SET state = $1", [state])

    assert [_insert | brought_back] = traces("deployments")

    assert for(
             ["update", ["state"], kept, was] <- brought_back,
             do: {was["state"], kept["state"]}
           ) ==
             [{"superseded", "pending"}, {"failed", "activating"}, {"withdrawn", "active"}]

    assert reported("deployments") == ~w(insert update update update)
  end

  test "a change of what no right hangs on is not traced" do
    person = person_fixture()
    id = Ecto.UUID.dump!(person.id)

    Repo.query!("UPDATE people SET name = 'Grace', confirmed_at = now() WHERE id = $1", [id])
    Repo.query!("UPDATE people SET email = email WHERE id = $1", [id])

    Repo.query!(
      "INSERT INTO second_factor_recovery_codes (id, person_id, code_hash, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, 'x', now())",
      [id]
    )

    Repo.query!("UPDATE second_factor_recovery_codes SET used_at = now()")

    assert Enum.map(traces("people"), &hd/1) == ["insert"]
    assert Enum.map(traces("second_factor_recovery_codes"), &hd/1) == ["insert"]
  end

  test "a used recovery code made unused is traced" do
    id = Ecto.UUID.dump!(person_fixture().id)

    Repo.query!(
      "INSERT INTO second_factor_recovery_codes (id, person_id, code_hash, used_at, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, 'x', now(), now())",
      [id]
    )

    Repo.query!("UPDATE second_factor_recovery_codes SET used_at = NULL")

    assert [["insert" | _], ["update", ["used_at"], _kept, _was]] =
             traces("second_factor_recovery_codes")
  end

  test "a row that a foreign key's cascade deletes is traced" do
    id = Ecto.UUID.dump!(person_fixture().id)

    Repo.query!(
      "INSERT INTO second_factors (id, person_id, kind, name, totp_secret, totp_last_step, inserted_at, updated_at) " <>
        "VALUES (gen_random_uuid(), $1, 'totp', 'phone', 'a-secret', 1, now(), now())",
      [id]
    )

    Repo.query!("DELETE FROM people WHERE id = $1", [id])

    assert Enum.map(traces("second_factors"), &hd/1) == ["insert", "delete"]
    assert Enum.map(traces("people"), &hd/1) == ["insert", "delete"]
  end

  test "a new password and a new address are named, never written down" do
    person = person_fixture()

    Repo.query!(
      "UPDATE people SET email = 'intruder@example.com', hashed_password = 'a-hash' WHERE id = $1",
      [Ecto.UUID.dump!(person.id)]
    )

    assert [_insert, ["update", ["email", "hashed_password"], %{} = kept, %{} = was]] =
             traces("people")

    assert {kept, was} == {%{}, %{}}

    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    [_insert, report] =
      column(
        "SELECT details::text FROM audit_events WHERE action = 'rights.change_outside' " <>
          "ORDER BY (details->>'change')::bigint"
      )

    refute report =~ "intruder"
    refute report =~ "a-hash"
    refute report =~ person.email
  end

  test "a change of whose a right is keeps who had it" do
    [had, has] = [person_fixture(), person_fixture()]

    Repo.query!(
      "INSERT INTO role_bindings (id, principal_id, role, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, 'ehos.administrator', now())",
      [Ecto.UUID.dump!(had.id)]
    )

    Repo.query!("UPDATE role_bindings SET principal_id = $1", [Ecto.UUID.dump!(has.id)])

    assert [_insert, ["update", ["principal_id"], kept, was]] = traces("role_bindings")
    assert kept == %{"principal_id" => has.id, "role" => "ehos.administrator"}
    assert was == %{"principal_id" => had.id}
  end

  describe "the governance plane's role" do
    test "reads the trace, and is refused every change of it" do
      as_runtime_role()

      assert {:ok, _} = Repo.query("SELECT count(*) FROM state_changes")

      for sql <- [
            "INSERT INTO state_changes (table_name, operation, row_id, columns, kept, was, database_role) " <>
              "VALUES ('role_bindings', 'insert', 'x', '{}', '{}', '{}', 'x')",
            "UPDATE state_changes SET table_name = 'x'",
            "DELETE FROM state_changes",
            "TRUNCATE state_changes",
            "SELECT nextval('state_changes_id_seq')"
          ],
          do: assert(refused(sql) == :insufficient_privilege, sql)
    end

    test "cannot switch off what traces a change or reports it" do
      as_runtime_role()

      for sql <- [
            "ALTER TABLE role_bindings DISABLE TRIGGER trace_change_of_rights",
            "DROP TRIGGER trace_change_of_rights ON role_bindings",
            "ALTER TABLE state_changes DISABLE TRIGGER report_change_outside",
            "ALTER TABLE audit_events DISABLE TRIGGER audit_events_name_their_transaction",
            "SET LOCAL session_replication_role = replica",
            "CREATE OR REPLACE FUNCTION public.report_change_outside() RETURNS trigger " <>
              "LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$"
          ],
          do: assert(refused(sql) == :insufficient_privilege, sql)
    end

    test "cannot hang the functions on a table of its own" do
      as_runtime_role()
      Repo.query!("CREATE TEMPORARY TABLE role_bindings (id uuid) ON COMMIT DROP")

      for function <- ~w(trace_change_of_rights report_change_outside) do
        assert refused(
                 "CREATE TRIGGER forged AFTER INSERT ON pg_temp.role_bindings " <>
                   "FOR EACH ROW EXECUTE FUNCTION public.#{function}('', '', '')"
               ) == :insufficient_privilege
      end
    end

    test "catches no trace in a temporary table of the same name" do
      person = person_fixture()
      as_runtime_role()

      Repo.query!(
        "CREATE TEMPORARY TABLE state_changes (LIKE public.state_changes INCLUDING ALL) ON COMMIT DROP"
      )

      Repo.query!("CREATE TEMPORARY TABLE audit_events (LIKE public.audit_events) ON COMMIT DROP")

      Repo.query!(
        "INSERT INTO role_bindings (id, principal_id, role, inserted_at) " <>
          "VALUES (gen_random_uuid(), $1, 'ehos.administrator', now())",
        [Ecto.UUID.dump!(person.id)]
      )

      Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

      assert column("SELECT count(*) FROM pg_temp.state_changes") == [0]
      assert column("SELECT count(*) FROM pg_temp.audit_events") == [0]
      assert Enum.map(traces("role_bindings"), &hd/1) == ["insert"]
      assert reported("role_bindings") == ["insert"]
    end
  end

  # Read from the catalogue, so that a table traced later is held to it too. No foreign key of
  # another table stands in the way: the refusal is the table's own.
  test "each traced table refuses TRUNCATE to the governance plane's role and to the owner" do
    traced = Map.keys(arguments())
    assert "role_bindings" in traced

    for table <- traced, do: without_foreign_keys_to(table)

    for table <- traced,
        do: assert(refused("TRUNCATE #{table}") == :restrict_violation, table)

    as_runtime_role()

    for table <- traced,
        do: assert(refused("TRUNCATE #{table}") == :insufficient_privilege, table)
  end

  test "even the owner cannot change, delete or empty the trace by accident" do
    Repo.query!("UPDATE people SET email = 'x@example.com' WHERE id = $1", [
      Ecto.UUID.dump!(person_fixture().id)
    ])

    # A table with a trigger still due at commit is not truncated in any case.
    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    for sql <- [
          "UPDATE state_changes SET table_name = 'x'",
          "DELETE FROM state_changes",
          "TRUNCATE state_changes"
        ],
        do: assert(refused(sql) == :restrict_violation, sql)
  end

  test "an audit row names its own transaction, whatever the insert says" do
    as_runtime_role()

    [[own?]] =
      Repo.query!(
        "INSERT INTO audit_events (id, via, action, outcome, transaction) " <>
          "VALUES (gen_random_uuid(), 'console', 'session.sign_in', 'allowed', '42') " <>
          "RETURNING transaction = pg_current_xact_id()"
      ).rows

    assert own?
  end

  test "a report has its own time, whatever time zone the session was set to" do
    person = person_fixture()
    Repo.query!("SET LOCAL TIME ZONE 'XXX+167'")

    Repo.query!("UPDATE people SET email = 'x@example.com' WHERE id = $1", [
      Ecto.UUID.dump!(person.id)
    ])

    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    times = column("SELECT occurred_at FROM audit_events WHERE action = 'rights.change_outside'")
    assert times != []
    for at <- times, do: assert(abs(NaiveDateTime.diff(at, NaiveDateTime.utc_now())) < 60)
  end

  defp as_runtime_role, do: Repo.query!("SET LOCAL ROLE ehos_app")

  defp column(sql, params \\ []),
    do: sql |> Repo.query!(params) |> Map.fetch!(:rows) |> Enum.concat()

  # The sandbox runs each query in a savepoint, so a refused one does not abort the transaction.
  defp refused(sql) do
    case Repo.query(sql) do
      {:ok, _result} -> false
      {:error, %Postgrex.Error{postgres: %{code: code}}} -> code
    end
  end

  defp traces(table) do
    Repo.query!(
      "SELECT operation, columns, kept, was FROM public.state_changes WHERE table_name = $1 ORDER BY id",
      [table]
    ).rows
  end

  defp reported(table) do
    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    column(
      "SELECT details->>'operation' FROM public.audit_events " <>
        "WHERE action = 'rights.change_outside' AND details->>'table' = $1 " <>
        "ORDER BY (details->>'change')::bigint",
      [table]
    )
  end

  # From the catalogue: bits 2, 3 and 4 of a trigger's type are insert, delete and update.
  defp triggers do
    Map.new(arguments_and_types(), fn [table, type, arguments] ->
      [untraced, emptied, _kept, _key] = arguments(arguments)

      operations =
        for {name, bit} <- [{"insert", 4}, {"update", 16}, {"delete", 8}],
            Bitwise.band(type, bit) != 0,
            do: name

      {table, {operations, String.split(untraced), String.split(emptied)}}
    end)
  end

  defp triggers_by_name do
    column(
      "SELECT tgname::text FROM pg_trigger WHERE tgname IN ('trace_change_of_rights', 'trace_deployment_brought_back')"
    )
  end

  defp arguments,
    do: Map.new(arguments_and_types(), fn [table, _type, given] -> {table, arguments(given)} end)

  # PostgreSQL ends each argument with a NUL. A row is named by its id, unless a fourth argument
  # names the columns of its key.
  defp arguments(given) do
    case given |> String.split(<<0>>) |> Enum.drop(-1) do
      [untraced, emptied, kept] -> [untraced, emptied, kept, "id"]
      [_untraced, _emptied, _kept, _key] = four -> four
    end
  end

  defp arguments_and_types do
    Repo.query!("""
    SELECT tgrelid::regclass::text, tgtype::int, tgargs FROM pg_trigger
    WHERE tgname = 'trace_change_of_rights' AND tgenabled = 'O'
      AND tgfoid = 'public.trace_change_of_rights'::regproc
    """).rows
  end

  defp columns(table), do: Enum.map(described(table), &hd/1)

  defp type(table, name) do
    [type] = for [^name, type, _nullable] <- described(table), do: type
    type
  end

  defp described(table) do
    Repo.query!(
      "SELECT column_name::text, udt_name::text, is_nullable = 'YES' FROM information_schema.columns " <>
        "WHERE table_schema = 'public' AND table_name = $1 ORDER BY ordinal_position",
      [table]
    ).rows
  end

  defp without_constraints(table) do
    names =
      column(
        "SELECT quote_ident(conname) FROM pg_constraint WHERE conrelid = $1::text::regclass AND contype IN ('f', 'c')",
        [table]
      )

    for name <- names, do: Repo.query!("ALTER TABLE #{table} DROP CONSTRAINT #{name}")
  end

  defp without_foreign_keys_to(table) do
    rows =
      Repo.query!(
        "SELECT conrelid::regclass::text, quote_ident(conname) FROM pg_constraint " <>
          "WHERE confrelid = $1::text::regclass AND contype = 'f'",
        [table]
      ).rows

    for [from, name] <- rows, do: Repo.query!("ALTER TABLE #{from} DROP CONSTRAINT #{name}")
  end

  # Such as the one that sets versions_in_force.writes from the version.
  defp without_other_triggers(table) do
    names =
      column(
        "SELECT quote_ident(tgname) FROM pg_trigger WHERE tgrelid = $1::text::regclass " <>
          "AND NOT tgisinternal AND tgfoid <> 'public.trace_change_of_rights'::regproc",
        [table]
      )

    for name <- names, do: Repo.query!("ALTER TABLE #{table} DISABLE TRIGGER #{name}")
  end

  defp any_row(table) do
    {names, values} =
      for([name, type, _nullable] <- described(table), do: {name, a_value(type)}) |> Enum.unzip()

    "(#{Enum.map_join(names, ", ", &quoted/1)}) VALUES (#{Enum.join(values, ", ")})"
  end

  defp changed(table, name), do: "#{quoted(name)} = #{another_value(type(table, name))}"

  # A column may have a keyword's name, such as `default`.
  defp quoted(name), do: ~s("#{name}")

  defp a_value("uuid"), do: "gen_random_uuid()"
  defp a_value("bool"), do: "true"
  defp a_value("bytea"), do: "'\\x01'"
  defp a_value("jsonb"), do: "'{}'"
  defp a_value("date"), do: "'2026-12-28'"
  defp a_value("timestamp"), do: "'2026-12-28 09:00:00'"
  defp a_value("_" <> _type), do: "'{}'"
  defp a_value("int" <> _bits), do: "1"
  defp a_value(_text), do: "'x'"

  defp another_value("uuid"), do: "gen_random_uuid()"
  defp another_value("bool"), do: "false"
  defp another_value("bytea"), do: "'\\x02'"
  defp another_value("jsonb"), do: "'{\"y\": 1}'"
  defp another_value("date"), do: "'2026-12-29'"
  defp another_value("timestamp"), do: "'2026-12-29 09:00:00'"
  defp another_value("_jsonb"), do: "ARRAY['{}'::jsonb]"
  defp another_value("_int" <> _bits), do: "'{2}'"
  defp another_value("_" <> _type), do: "'{y}'"
  defp another_value("int" <> _bits), do: "2"
  defp another_value(_text), do: "'y'"
end
