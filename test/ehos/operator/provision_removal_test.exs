defmodule Ehos.Operator.ProvisionRemovalTest do
  # D-170: the drop mark, what the Job does once a binding's data was ready, and the removal of a
  # binding's roles and groups on a database outside the installation, as its managing role against
  # the test database's PostgreSQL, inside the sandbox's transaction, so the roles are rolled back
  # with it. Roles are the server's, so each test names its own.
  use Ehos.DataCase, async: true

  alias Ehos.Operator.{Binding, Grants, Provision, Reclaim}

  @moduletag evidence: "D-170"

  setup do
    suffix = System.unique_integer([:positive])
    managing = "removal_managing_#{suffix}"
    administrator = "removal_dba_#{suffix}"
    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("GRANT CREATE ON DATABASE #{database()} TO #{managing}")
    # D-189: the administrator's preparation, so the Job grants CONNECT to what it makes.
    Repo.query!("GRANT CONNECT ON DATABASE #{database()} TO #{managing} WITH GRANT OPTION")
    Repo.query!("CREATE ROLE #{administrator} NOLOGIN")
    application = "ledger#{suffix}"

    binding = %Binding{
      application: application,
      environment: "pr-1",
      resource: "external",
      schema: "ehos_#{application}_pr_1",
      reclaim: true
    }

    request = %{
      binding: binding,
      passwords: %{owner: Binding.new_password(), app: Binding.new_password()},
      limits: %{owner: 5, app: 20},
      administrator: administrator
    }

    %{managing: managing, binding: binding, request: request}
  end

  defp database, do: Repo.query!("SELECT current_database()").rows |> hd() |> hd()

  # Runs `fun` with a query as `role`, then hands the connection back to the test's own role.
  defp as(role, fun) do
    Repo.query!("SET LOCAL ROLE #{role}")
    result = fun.(fn sql, params -> Repo.query!(sql, params).rows end)
    Repo.query!("RESET ROLE")
    result
  end

  defp provisioned(managing, request), do: as(managing, &Provision.provisioned(&1, request))

  defp removed(managing, binding), do: as(managing, &Provision.removed(&1, %{binding: binding}))

  defp roles(binding) do
    Repo.query!(
      "SELECT rolname, shobj_description(oid, 'pg_authid') FROM pg_roles " <>
        "WHERE rolname LIKE $1 ORDER BY rolname",
      [binding.schema <> "\\_%"]
    ).rows
  end

  # The roles granted CONNECT on the database, from its own list of grants (D-189).
  defp connect_granted do
    Repo.query!(
      "SELECT r.rolname::text FROM pg_database d, aclexplode(d.datacl) a " <>
        "JOIN pg_roles r ON r.oid = a.grantee " <>
        "WHERE d.datname = current_database() AND a.privilege_type = 'CONNECT'"
    ).rows
    |> List.flatten()
  end

  defp schema?(schema),
    do: Repo.query!("SELECT FROM pg_namespace WHERE nspname = $1", [schema]).rows != []

  # What the reclaim Job does, as the owner role: the schema and everything in it.
  defp reclaimed(binding) do
    owner = Binding.role_name(binding, :owner)

    as(owner, fn query ->
      Enum.each(Reclaim.statements(binding.schema, owner), &query.(&1, []))
    end)
  end

  describe "the drop mark" do
    test "is on each role it makes for a binding whose data is dropped",
         %{managing: managing, binding: binding, request: request} do
      assert %{"provisioned" => true} = provisioned(managing, request)

      assert roles(binding) ==
               for(
                 role <- [:app, :owner, :read, :write],
                 do: [
                   Binding.role_name(binding, role),
                   Binding.comment(binding, role) <> Provision.drop_mark()
                 ]
               )
    end

    test "is not on a role made for a binding whose data is kept",
         %{managing: managing, binding: binding, request: request} do
      kept = %{binding | reclaim: false}
      provisioned(managing, %{request | binding: kept})

      assert roles(binding) ==
               for(
                 role <- [:app, :owner, :read, :write],
                 do: [Binding.role_name(binding, role), Binding.comment(binding, role)]
               )
    end

    # A removed production environment's data is kept; an ephemeral environment of the same name
    # later must not take it, or its teardown would drop it (D-100).
    test "keeps a binding whose data is dropped from roles made for data that is kept",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, %{request | binding: %{binding | reclaim: false}})
      before = roles(binding)
      names = for role <- [:app, :owner, :read, :write], do: Binding.role_name(binding, role)

      assert provisioned(managing, request) == %{
               "provisioned" => false,
               "reason" => "DataKept",
               "message" =>
                 "The role #{Enum.join(names, ", ")} was made for data that is kept, and this " <>
                   "deployment's data is dropped with it: EHOS does not take that data. The " <>
                   "administrator of the database drops the kept roles and schema, or keeps them."
             }

      assert roles(binding) == before
    end

    # An ephemeral environment's roles a teardown left: a production environment of the same name
    # must not keep its data under roles a later teardown takes for its own (D-100).
    test "keeps a binding whose data is kept from roles made to be dropped",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      before = roles(binding)
      names = for role <- [:app, :owner, :read, :write], do: Binding.role_name(binding, role)

      assert provisioned(managing, %{request | binding: %{binding | reclaim: false}}) == %{
               "provisioned" => false,
               "reason" => "DataKept",
               "message" =>
                 "The role #{Enum.join(names, ", ")} was made for data that is dropped with its " <>
                   "deployment, and this deployment's data is kept: EHOS does not keep its data " <>
                   "under it. The administrator of the database drops the roles and the schema " <>
                   "left there."
             }

      assert roles(binding) == before
    end

    test "is never written on a role that is there",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      before = roles(binding)

      assert %{"provisioned" => true} = provisioned(managing, request)
      assert roles(binding) == before
    end
  end

  describe "once a deployment had the data ready" do
    test "makes no schema that is not there, and nothing else",
         %{managing: managing, binding: binding, request: request} do
      ready = %{request | binding: %{binding | data_ready: true}}
      schema = binding.schema

      assert provisioned(managing, ready) == %{
               "provisioned" => false,
               "reason" => "DataGone",
               "message" =>
                 "The schema #{schema} is not on the database, though an earlier deployment " <>
                   "had its data ready there: the entry's host, port or database may now name " <>
                   "another database, or the schema was dropped. EHOS makes no empty schema in " <>
                   "its place. If the schema was dropped on purpose, a person who manages " <>
                   "resources starts the application again without data on the page of the " <>
                   "environment, then deploys a new version. If not, the administrator of the " <>
                   "installation puts the entry or the data back."
             }

      refute schema?(schema)
      assert roles(binding) == []
    end

    test "provisions where the schema is there",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)

      assert %{"provisioned" => true} =
               provisioned(managing, %{request | binding: %{binding | data_ready: true}})
    end
  end

  describe "a removal" do
    test "drops the two roles and the two groups once the reclaim Job dropped the schema",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      owner = Binding.role_name(binding, :owner)
      app = Binding.role_name(binding, :app)

      # What the grants Job gives, and what the application's migrations make, as the owner.
      as(owner, fn query ->
        Enum.each(Grants.statements(binding.schema, owner, app), &query.(&1, []))
        query.("CREATE TABLE #{binding.schema}.entries (id bigserial PRIMARY KEY)", [])

        query.(
          "CREATE FUNCTION #{binding.schema}.one() RETURNS int AS 'SELECT 1' LANGUAGE sql",
          []
        )
      end)

      reclaimed(binding)

      assert removed(managing, binding) == %{
               "provisioned" => true,
               "reason" => "Removed",
               "message" => "The roles and the groups of #{binding.schema} are dropped."
             }

      assert roles(binding) == []
    end

    test "is done again with nothing left to drop",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      reclaimed(binding)
      removed(managing, binding)

      assert removed(managing, binding) == %{
               "provisioned" => true,
               "reason" => "Removed",
               "message" => "The roles and the groups of #{binding.schema} are dropped."
             }
    end

    # Before the reclaim Job: a binding whose provisioning made nothing there is done.
    test "is done where the binding has no role and no schema", %{
      managing: managing,
      binding: binding
    } do
      assert %{"provisioned" => true, "reason" => "Removed"} = removed(managing, binding)
    end

    # A schema of the binding's name that another role owns is not the binding's data.
    test "drops the roles while a schema of the name that another role owns stays",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      reclaimed(binding)
      other = "removal_other_#{System.unique_integer([:positive])}"
      Repo.query!("CREATE ROLE #{other} NOLOGIN")
      Repo.query!("CREATE SCHEMA #{binding.schema} AUTHORIZATION #{other}")

      assert %{"provisioned" => true, "reason" => "Removed"} = removed(managing, binding)
      assert roles(binding) == []
      assert schema?(binding.schema)
    end

    test "drops nothing while the schema is there",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)

      assert removed(managing, binding) == %{
               "provisioned" => false,
               "reason" => "SchemaNotDropped",
               "message" =>
                 "The schema #{binding.schema} is still there: its roles are dropped only once " <>
                   "the reclaim Job has dropped it."
             }

      assert length(roles(binding)) == 4
    end

    # D-189: the reclaim Job signs in as the owner role, which a provisioning before D-189 granted
    # no CONNECT of its own, once PUBLIC has none.
    test "grants the owner role CONNECT before the reclaim Job, for a binding provisioned before",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      owner = Binding.role_name(binding, :owner)
      Repo.query!(~s|SET LOCAL ROLE #{managing}|)
      Repo.query!(~s|REVOKE CONNECT ON DATABASE "#{database()}" FROM "#{owner}"|)
      Repo.query!("RESET ROLE")
      refute owner in connect_granted()

      assert %{"reason" => "SchemaNotDropped"} = removed(managing, binding)
      assert owner in connect_granted()
    end

    # Review of D-189's build: without the grant option the GRANT only warns, and the reclaim Job
    # would fail to sign in with no line saying why.
    test "refuses before the reclaim Job when the managing role may not grant CONNECT",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      owner = Binding.role_name(binding, :owner)

      Repo.query!(
        "REVOKE GRANT OPTION FOR CONNECT ON DATABASE #{database()} FROM #{managing} CASCADE"
      )

      refute owner in connect_granted()

      assert %{"provisioned" => false, "reason" => "ManagingRoleRefused"} =
               removed(managing, binding)
    end

    # Before the reclaim Job, so a schema of roles not made to be dropped is never dropped.
    test "drops none of the roles, and says so while the schema is there, when one was not made to be dropped",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, %{request | binding: %{binding | reclaim: false}})
      names = for role <- [:app, :owner, :read, :write], do: Binding.role_name(binding, role)

      assert removed(managing, binding) == %{
               "provisioned" => false,
               "reason" => "RoleKept",
               "message" =>
                 "The roles #{Enum.join(names, ", ")} are not made by EHOS to be dropped with " <>
                   "#{binding.application} in pr-1: EHOS keeps them, the binding's other roles " <>
                   "and its schema. The administrator of the database drops them."
             }

      assert length(roles(binding)) == 4
      assert schema?(binding.schema)
    end

    # A role of the same name another made, its comment copied, is not the managing role's own.
    test "drops no role another role made, though its comment is the binding's",
         %{managing: managing, binding: binding} do
      forger = "removal_forger_#{System.unique_integer([:positive])}"
      read = Binding.role_name(binding, :read)

      comment =
        String.replace(Binding.comment(binding, :read) <> Provision.drop_mark(), "'", "''")

      Repo.query!("CREATE ROLE #{forger} NOLOGIN CREATEROLE")
      Repo.query!("SET LOCAL ROLE #{forger}")
      Repo.query!("CREATE ROLE #{read} NOLOGIN")
      Repo.query!("COMMENT ON ROLE #{read} IS '#{comment}'")
      Repo.query!("GRANT #{read} TO #{managing} WITH ADMIN TRUE")
      Repo.query!("RESET ROLE")

      assert %{"provisioned" => false, "reason" => "RoleKept"} = removed(managing, binding)
      assert [[^read, _comment]] = roles(binding)
    end

    # The sandbox runs each statement apart: that the Job's transaction then keeps every role is
    # Ehos.Operator.ProvisionTransactionTest's.
    test "says the server's reason for a role that still owns something",
         %{managing: managing, binding: binding, request: request} do
      provisioned(managing, request)
      reclaimed(binding)
      owner = Binding.role_name(binding, :owner)
      # Something the owner role owns outside its schema, which no reclaim drops.
      Repo.query!("CREATE TABLE public.#{binding.schema}_left (id int)")
      Repo.query!("ALTER TABLE public.#{binding.schema}_left OWNER TO #{owner}")

      error =
        assert_raise Postgrex.Error, fn ->
          as(managing, &Provision.removed(&1, %{binding: binding}))
        end

      assert %{"provisioned" => false, "reason" => "ProvisioningFailed", "message" => message} =
               Provision.statement_refused(error, "provisioning")

      assert message =~ "cannot be dropped because some objects depend on it"
    end
  end
end
