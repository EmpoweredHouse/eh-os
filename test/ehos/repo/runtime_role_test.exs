defmodule Ehos.Repo.RuntimeRoleTest do
  # The tests take the runtime role inside the sandbox's transaction, which rolls it back.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  @moduletag evidence: "D-39"

  @role "ehos_app"

  # What the governance plane's server may do on each table. Everything else it may not.
  @writable ~w(SELECT INSERT UPDATE DELETE)
  @append_only ~w(SELECT INSERT)
  @removed_whole ~w(SELECT INSERT DELETE)
  @read_only ~w(SELECT)

  defp as_runtime_role(fun) do
    Repo.query!("SET LOCAL ROLE #{@role}")
    fun.()
  end

  # The sandbox runs each query in a savepoint of its own, so a refused statement does not abort
  # the test's transaction. Returns the error's code, or false when the statement ran.
  defp refused?(sql, params \\ []) do
    case Repo.query(sql, params) do
      {:ok, _} -> false
      {:error, %Postgrex.Error{postgres: %{code: code}}} -> code
    end
  end

  test "every table grants the runtime role what its kind allows, and nothing more" do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT c.relname,
               array_agg(DISTINCT p.privilege_type ORDER BY p.privilege_type)
                 FILTER (WHERE p.privilege_type IS NOT NULL)
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
        LEFT JOIN information_schema.role_table_grants p
          ON p.table_name = c.relname AND p.table_schema = 'public' AND p.grantee = $1
        WHERE c.relkind = 'r'
        GROUP BY c.relname
        """,
        [@role]
      )

    expected = fn
      "audit_events" -> @append_only
      # D-123: what a deployment carried is never changed (#774).
      "deployment_graph_documents" -> @append_only
      # D-134: and what it carried of its contracts' and process modules' (#884).
      "deployment_graph_parts" -> @append_only
      # D-146: a graph document is never changed, and removed once nothing keeps it, with the build
      # that brought it; its names go with it by their foreign key, and are otherwise never removed,
      # since a promotion's check reads them (D-132, #1032).
      "graph_documents" -> @removed_whole
      "graph_document_names" -> @append_only
      # D-146: a build, and the documents it holds, are never changed, and are removed whole (#1032).
      "application_builds" -> @removed_whole
      "build_graph_documents" -> @removed_whole
      # D-214: an assistant document is never changed, and removed once nothing names it.
      "assistant_documents" -> @removed_whole
      # D-EI: an export document is never changed, and removed once nothing names it.
      "ei_export_documents" -> @removed_whole
      # D-216: a decided request about a parked message is never changed, and removed once the
      # cluster takes it (#2129).
      "parked_requests" -> @removed_whole
      # D-EI: an activation in production, what the domain feed made of it, and the item and the
      # parts it wrote, are never changed or removed.
      "domain_activations" -> @append_only
      "domain_feed_outcomes" -> @append_only
      "domain_feed_items" -> @append_only
      "domain_feed_parts" -> @append_only
      "schema_migrations" -> @read_only
      "installed_versions" -> @read_only
      # D-266: the database writes what changed who may do what; the server only reads it.
      "state_changes" -> @read_only
      _table -> @writable
    end

    for [table, privileges] <- rows do
      assert Enum.sort(privileges || []) == Enum.sort(expected.(table)),
             "#{table} grants #{@role} #{inspect(privileges)}"
    end

    assert Enum.any?(rows, &(hd(&1) == "people"))
  end

  test "the runtime role reads and writes the application's tables" do
    person = person_fixture()

    as_runtime_role(fn ->
      refute refused?("UPDATE people SET updated_at = now() WHERE id = $1", [
               Ecto.UUID.dump!(person.id)
             ])

      refute refused?("SELECT count(*) FROM role_bindings")
    end)
  end

  test "the runtime role cannot change the schema or the record of migrations" do
    as_runtime_role(fn ->
      assert refused?("ALTER TABLE people ADD COLUMN nickname text") == :insufficient_privilege
      assert refused?("DROP TABLE people") == :insufficient_privilege
      assert refused?("CREATE TABLE intruder (id int)") == :insufficient_privilege
      assert refused?("DELETE FROM schema_migrations") == :insufficient_privilege
    end)
  end
end
