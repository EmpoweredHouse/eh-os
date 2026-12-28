defmodule Ehos.Repo.RightsTraceTest do
  # D-262: the database writes down each change of a table that holds rights. Each test is one
  # transaction that is rolled back, so the report due at commit is asked for with SET CONSTRAINTS;
  # Ehos.Audit.ChangesOutsideTest commits. A test of one table drops that table's constraints, whose
  # lock would stop another test, so none runs beside these.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures

  @moduletag evidence: "D-262"

  @every ~w(insert update delete)

  # Each table that holds rights: what is traced, the columns whose change is (every one, or
  # these), and those traced only once they are emptied.
  @rights %{
    "role_bindings" => {@every, :every, []},
    "versions_in_force" => {@every, :every, []},
    "manifest_versions" => {@every, :every, []},
    "deployments" => {~w(insert update), ~w(spec image image_digest), []},
    "environments" => {~w(update), ~w(type application_id), []},
    "agents" => {@every, :every, []},
    "deployment_identities" => {@every, :every, []},
    "github_accounts" => {@every, :every, []},
    "people_agreements" => {@every, :every, []},
    "service_agreements" => {@every, :every, []},
    "mail_agreements" => {@every, :every, []},
    "sign_in_agreements" => {@every, :every, []},
    "assistant_clients" => {@every, :every, []},
    "environment_template_role_entries" => {@every, :every, []},
    "environment_template_people_agreements" => {@every, :every, []},
    "environment_template_service_entries" => {@every, :every, []},
    "people" =>
      {~w(update delete), ~w(email hashed_password disabled_at new_password_required_at), []},
    "person_email_changes" => {~w(insert update), :every, []},
    "second_factors" =>
      {@every,
       ~w(person_id kind totp_secret passkey_credential_id passkey_public_key passkey_user_handle),
       []},
    "second_factor_recovery_codes" => {~w(insert update), ~w(person_id code_hash), ~w(used_at)},
    "second_factor_requirement" => {@every, :every, []}
  }

  @sessions "a forged one is a forged sign-in, whose decisions are recorded under the wrong name"
  @no_right "it changes no one's rights, though a change can do harm"
  @names "a row holds no right until another table names it"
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
    "principals" => @names,
    "workloads" => @names,
    "applications" => @names,
    "environment_templates" => @names,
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
    "licenses" => @licensing,
    "license_revocations" => @licensing,
    "licensing_enterprise_request" => @licensing,
    "licensing_feature_ends" => @licensing,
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
           "say whether a change of these by hand gives a right that lasts, and trace it if so (D-262)"

    assert named -- tables == []
    assert named == Enum.uniq(named)
  end

  test "each table that holds rights has the trigger for it, and no other table has one" do
    assert triggers() == @rights
  end

  test "each column a trigger names is one of its table" do
    for {table, arguments} <- arguments(),
        name <- Enum.flat_map(arguments, &String.split/1),
        name != "*" do
      assert name in columns(table), "#{table} has no column #{name}, which its trigger names"
    end
  end

  test "no trigger keeps the value of a secret, a key, a hash, a token or an email address" do
    for {table, [_traced, _emptied, kept]} <- arguments(), name <- String.split(kept) do
      refute name =~
               ~r/email|password\z|secret|token|hash|key|handle|credential|totp|canonical|spec/,
             "#{table}'s trigger keeps #{name}"

      refute type(table, name) in ["bytea", "citext"], "#{table}'s trigger keeps #{name}"
    end
  end

  # A row made by hand, past every check that is EHOS's or the database's.
  for {table, {operations, traced, _emptied}} <- @rights do
    test "a change of #{table} with no decision beside it is traced and reported" do
      table = unquote(table)
      operations = unquote(operations)
      without_constraints(table)

      Repo.query!("INSERT INTO #{table} #{any_row(table)}")
      Repo.query!("UPDATE #{table} SET #{changed(table, unquote(traced))}")
      Repo.query!("DELETE FROM #{table}")

      assert Enum.map(traces(table), &hd/1) == operations
      assert reported(table) == operations
    end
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

    assert traces("people") == []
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
    assert Enum.map(traces("people"), &hd/1) == ["delete"]
  end

  test "a new password and a new address are named, never written down" do
    person = person_fixture()

    Repo.query!(
      "UPDATE people SET email = 'intruder@example.com', hashed_password = 'a-hash' WHERE id = $1",
      [Ecto.UUID.dump!(person.id)]
    )

    assert traces("people") == [["update", ["email", "hashed_password"], %{}, %{}]]

    Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")

    [report] =
      column("SELECT details::text FROM audit_events WHERE action = 'rights.change_outside'")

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
                   "FOR EACH ROW EXECUTE FUNCTION public.#{function}('*', '', '')"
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
      assert column("SELECT count(*) FROM public.state_changes") == [1]
      assert reported("role_bindings") == ["insert"]
    end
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

    [at] = column("SELECT occurred_at FROM audit_events WHERE action = 'rights.change_outside'")
    assert abs(NaiveDateTime.diff(at, NaiveDateTime.utc_now())) < 60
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
      [traced, emptied, _kept] = arguments(arguments)

      operations =
        for {name, bit} <- [{"insert", 4}, {"update", 16}, {"delete", 8}],
            Bitwise.band(type, bit) != 0,
            do: name

      traced = if traced == "*", do: :every, else: String.split(traced)
      {table, {operations, traced, String.split(emptied)}}
    end)
  end

  defp arguments,
    do: Map.new(arguments_and_types(), fn [table, _type, given] -> {table, arguments(given)} end)

  # PostgreSQL ends each argument with a NUL.
  defp arguments(given), do: given |> String.split(<<0>>) |> Enum.take(3)

  defp arguments_and_types do
    Repo.query!("""
    SELECT tgrelid::regclass::text, tgtype::int, tgargs FROM pg_trigger
    WHERE tgfoid = 'public.trace_change_of_rights'::regproc AND tgenabled = 'O'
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

  defp any_row(table) do
    {names, values} =
      for([name, type, _nullable] <- described(table), do: {name, a_value(type)}) |> Enum.unzip()

    "(#{Enum.join(names, ", ")}) VALUES (#{Enum.join(values, ", ")})"
  end

  # Each traced column takes another value; of every column, all but the id.
  defp changed(table, :every), do: changed(table, columns(table) -- ["id"])

  defp changed(table, names),
    do: Enum.map_join(names, ", ", &"#{&1} = #{another_value(type(table, &1))}")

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
  defp another_value("_" <> _type), do: "'{y}'"
  defp another_value("int" <> _bits), do: "2"
  defp another_value(_text), do: "'y'"
end
