defmodule Ehos.Operator.ProvisionTransactionTest do
  # D-170: the provisioning's own transaction, as the Job runs it: outside the sandbox, on a
  # connection that acts as a managing role of the test's own, so what it makes is committed, and
  # dropped when the test ends. Not async: granting CREATE on the database locks its row in
  # pg_database, which every sandboxed test of Ehos.Operator.ProvisionTest holds until it ends.
  use ExUnit.Case, async: false

  alias Ehos.Operator.{Binding, Grants, Provision}
  alias Ehos.Repo

  @moduletag evidence: "D-170"

  setup do
    config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
    suffix = System.unique_integer([:positive])
    managing = "provision_tx_#{suffix}"
    application = "tx#{suffix}"
    schema = "ehos_#{application}_stand_in"
    {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
    Postgrex.query!(admin, "CREATE ROLE #{managing} NOLOGIN CREATEROLE", [])
    Postgrex.query!(admin, "GRANT CREATE ON DATABASE #{database()} TO #{managing}", [])

    Postgrex.query!(
      admin,
      "GRANT CONNECT ON DATABASE #{database()} TO #{managing} WITH GRANT OPTION",
      []
    )

    on_exit(fn ->
      {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
      Postgrex.query!(admin, "DROP SCHEMA IF EXISTS #{schema}", [])
      dropped(admin, schema, managing)
      Postgrex.query!(admin, "DROP ROLE IF EXISTS #{managing}", [])
    end)

    {:ok, conn} =
      Postgrex.start_link(
        Keyword.merge(config,
          pool_size: 1,
          after_connect: &Postgrex.query!(&1, "SET ROLE #{managing}", [])
        )
      )

    request = %{
      binding: %Binding{
        application: application,
        environment: "stand-in",
        resource: "external",
        schema: schema
      },
      passwords: %{owner: password(), app: password()},
      limits: %{owner: 5, app: 20},
      administrator: nil
    }

    %{admin: admin, conn: conn, request: request, schema: schema, managing: managing}
  end

  describe "the Job's transaction" do
    test "commits what it made", %{admin: admin, conn: conn, request: request, schema: schema} do
      assert {:ok, %{"provisioned" => true}} =
               Postgrex.transaction(conn, &Provision.transaction(&1, request))

      assert %{rows: [[_owner]]} =
               Postgrex.query!(admin, "SELECT nspowner FROM pg_namespace WHERE nspname = $1", [
                 schema
               ])
    end

    test "rolls everything back on a refusal", %{
      admin: admin,
      conn: conn,
      request: request,
      schema: schema
    } do
      Postgrex.query!(admin, "CREATE ROLE #{schema}_write NOLOGIN", [])

      assert {:error, %{"reason" => "RoleTaken"}} =
               Postgrex.transaction(conn, &Provision.transaction(&1, request))

      assert made(admin, schema) == ["#{schema}_write"]
    end

    test "rolls everything back on a statement the server refuses, and names no statement", %{
      admin: admin,
      conn: conn,
      request: request,
      schema: schema
    } do
      # It may make roles, and not the schema, after the roles are made.
      Postgrex.query!(
        admin,
        "REVOKE CREATE ON DATABASE #{database()} FROM provision_tx_#{String.trim_leading(request.binding.application, "tx")}",
        []
      )

      assert {:error, %{"reason" => "ManagingRoleRefused", "message" => message}} =
               Postgrex.transaction(conn, &Provision.transaction(&1, request))

      refute message =~ "SCRAM"
      assert made(admin, schema) == []
    end
  end

  describe "the removal's transaction" do
    setup :provisioned_to_drop

    # D-170: PostgreSQL's plain DROP ROLE refuses a role that owns something, and none of the
    # binding's four roles is dropped then.
    test "keeps every role when one still owns something", %{
      admin: admin,
      conn: conn,
      binding: binding,
      schema: schema
    } do
      config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
      left = "public.#{schema}_left"

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
        Postgrex.query!(admin, "DROP TABLE IF EXISTS #{left}", [])
      end)

      Postgrex.query!(admin, "CREATE TABLE #{left} (id int)", [])
      Postgrex.query!(admin, "ALTER TABLE #{left} OWNER TO #{schema}_owner", [])

      assert {:error, %{"reason" => "ProvisioningFailed", "message" => message}} =
               Postgrex.transaction(conn, &Provision.removal_transaction(&1, %{binding: binding}))

      assert message =~ "cannot be dropped because some objects depend on it"
      assert length(made(admin, schema)) == 4
    end

    test "commits the drop of the four roles", %{
      admin: admin,
      conn: conn,
      binding: binding,
      schema: schema
    } do
      assert {:ok, %{"provisioned" => true, "reason" => "Removed"}} =
               Postgrex.transaction(conn, &Provision.removal_transaction(&1, %{binding: binding}))

      assert made(admin, schema) == []
    end
  end

  # Review of D-189's build: a GRANT on the database writes its row in pg_database, and a second
  # transaction that writes it meanwhile fails once the first commits. A Job waits for another's.
  describe "two Jobs on one database" do
    test "the second waits for the first's grants, then grants its own", %{
      admin: admin,
      conn: conn,
      request: request
    } do
      config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
      other = "provision_other_#{System.unique_integer([:positive])}"
      Postgrex.query!(admin, "CREATE ROLE #{other} NOLOGIN", [])

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
        Postgrex.query!(admin, "REVOKE CONNECT ON DATABASE #{database()} FROM #{other}", [])
        Postgrex.query!(admin, "DROP ROLE IF EXISTS #{other}", [])
      end)

      {:ok, first} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
      [[backend]] = Postgrex.query!(conn, "SELECT pg_backend_pid()", []).rows
      test = self()

      # Another Job's transaction, which has written the database's grants and not committed.
      holder =
        Task.async(fn ->
          Postgrex.transaction(first, fn first ->
            # Ehos.Operator.Provision's lock on the database's grants.
            Postgrex.query!(first, "SELECT pg_advisory_xact_lock($1)", [0x45484447])
            Postgrex.query!(first, "GRANT CONNECT ON DATABASE #{database()} TO #{other}", [])
            send(test, :held)
            receive do: (:commit -> :ok)
          end)
        end)

      assert_receive :held, 5_000

      second =
        Task.async(fn -> Postgrex.transaction(conn, &Provision.transaction(&1, request)) end)

      # The second waits on a lock, the advisory one or, without it, the row's: then the first
      # commits.
      waiting(admin, backend)
      send(holder.pid, :commit)

      assert {:ok, :ok} = Task.await(holder)
      assert {:ok, %{"provisioned" => true}} = Task.await(second, 15_000)
    end
  end

  # D-189: the answer before the reclaim Job is a refusal, and still commits the owner role's
  # CONNECT, which the reclaim Job signs in with.
  describe "the removal's transaction before the reclaim Job" do
    test "commits the owner role's CONNECT", %{admin: admin, conn: conn, request: request} do
      binding = %{request.binding | reclaim: true}

      {:ok, %{"provisioned" => true}} =
        Postgrex.transaction(conn, &Provision.transaction(&1, %{request | binding: binding}))

      owner = Binding.role_name(binding, :owner)
      Postgrex.query!(conn, ~s|REVOKE CONNECT ON DATABASE "#{database()}" FROM "#{owner}"|, [])
      refute owner in connect_granted(admin)

      assert {:ok, %{"reason" => "SchemaNotDropped"}} =
               Postgrex.transaction(conn, &Provision.removal_transaction(&1, %{binding: binding}))

      assert owner in connect_granted(admin)
    end
  end

  defp waiting(admin, backend, tries \\ 200) do
    case Postgrex.query!(admin, "SELECT count(*) FROM pg_locks WHERE pid = $1 AND NOT granted", [
           backend
         ]).rows do
      [[0]] when tries > 0 ->
        Process.sleep(25)
        waiting(admin, backend, tries - 1)

      [[0]] ->
        flunk("the second Job never waited on a lock")

      _waiting ->
        :ok
    end
  end

  defp connect_granted(admin) do
    Postgrex.query!(
      admin,
      "SELECT r.rolname::text FROM pg_database d, aclexplode(d.datacl) a " <>
        "JOIN pg_roles r ON r.oid = a.grantee " <>
        "WHERE d.datname = current_database() AND a.privilege_type = 'CONNECT'",
      []
    ).rows
    |> List.flatten()
  end

  # What the provisioning made for a binding whose data is dropped, committed, and its schema
  # dropped as the reclaim Job would.
  defp provisioned_to_drop(%{admin: admin, conn: conn, request: request, schema: schema}) do
    binding = %{request.binding | reclaim: true}

    {:ok, %{"provisioned" => true}} =
      Postgrex.transaction(conn, &Provision.transaction(&1, %{request | binding: binding}))

    Postgrex.query!(admin, "DROP SCHEMA #{schema}", [])
    %{binding: binding}
  end

  # D-187: what the chart's README gives the database's administrator to drop data kept from a
  # deployment removed from production: run as the role that made the managing role, which is no
  # superuser, signed in as itself, with no password of EHOS's roles.
  describe "the statements that drop kept data" do
    setup %{admin: admin, conn: conn, request: request, schema: schema} do
      config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
      suffix = System.unique_integer([:positive])
      dba = "kept_dba_#{suffix}"
      manager = "kept_manager_#{suffix}"
      dba_password = password()

      Postgrex.query!(admin, "CREATE ROLE #{dba} LOGIN CREATEROLE PASSWORD '#{dba_password}'", [])
      Postgrex.query!(admin, "GRANT CREATE ON DATABASE #{database()} TO #{dba}", [])

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

        Postgrex.query!(admin, "DROP SCHEMA IF EXISTS #{schema} CASCADE", [])
        dropped(admin, schema, manager)

        for sql <- [
              "DROP ROLE IF EXISTS #{manager}",
              "REVOKE CREATE ON DATABASE #{database()} FROM #{dba}",
              "DROP ROLE IF EXISTS #{dba}"
            ],
            do: Postgrex.query!(admin, sql, [])
      end)

      {:ok, as_dba} =
        Postgrex.start_link(
          Keyword.merge(config, pool_size: 1, username: dba, password: dba_password)
        )

      # The administrator makes the managing role, as the guide says; EHOS provisions as it.
      Postgrex.query!(as_dba, "CREATE ROLE #{manager} NOLOGIN CREATEROLE", [])
      Postgrex.query!(admin, "GRANT CREATE ON DATABASE #{database()} TO #{manager}", [])

      Postgrex.query!(
        admin,
        "GRANT CONNECT ON DATABASE #{database()} TO #{manager} WITH GRANT OPTION",
        []
      )

      Postgrex.query!(conn, "SET ROLE #{manager}", [])

      {:ok, %{"provisioned" => true}} =
        Postgrex.transaction(conn, &Provision.transaction(&1, request))

      # The grants Job's default privileges, and a table the migrations made, as the owner.
      owner = "#{schema}_owner"
      Postgrex.query!(admin, "SET ROLE #{owner}", [])

      for sql <-
            Grants.statements(schema, owner, "#{schema}_app") ++
              ["CREATE TABLE #{schema}.entries (id bigserial PRIMARY KEY)"],
          do: Postgrex.query!(admin, sql, [])

      Postgrex.query!(admin, "RESET ROLE", [])

      %{as_dba: as_dba, manager: manager}
    end

    test "drop the schema and its four roles, as the administrator's own role", %{
      admin: admin,
      as_dba: as_dba,
      manager: manager,
      schema: schema
    } do
      refute Postgrex.query!(
               as_dba,
               "SELECT rolsuper FROM pg_roles WHERE rolname = current_user",
               []
             ).rows ==
               [[true]]

      for sql <- [
            ~s|GRANT "#{manager}" TO CURRENT_USER WITH INHERIT FALSE, SET TRUE|,
            ~s|SET ROLE "#{manager}"|,
            ~s|GRANT "#{schema}_owner" TO "#{manager}" WITH INHERIT FALSE, SET TRUE|,
            ~s|SET ROLE "#{schema}_owner"|,
            ~s|DROP SCHEMA "#{schema}" CASCADE|,
            ~s|ALTER DEFAULT PRIVILEGES FOR ROLE "#{schema}_owner" GRANT EXECUTE ON ROUTINES TO PUBLIC|,
            ~s|SET ROLE "#{manager}"|,
            ~s|REVOKE "#{schema}_owner" FROM "#{manager}"|,
            # D-189: the CONNECT the provisioning granted them, which DROP ROLE would refuse.
            ~s|REVOKE CONNECT ON DATABASE "#{database()}" FROM "#{schema}_read", "#{schema}_write", "#{schema}_app", "#{schema}_owner"|,
            ~s|DROP ROLE "#{schema}_read", "#{schema}_write", "#{schema}_app", "#{schema}_owner"|,
            "RESET ROLE",
            ~s|REVOKE "#{manager}" FROM CURRENT_USER|
          ],
          do: Postgrex.query!(as_dba, sql, [])

      assert made(admin, schema) == []

      assert Postgrex.query!(admin, "SELECT 1 FROM pg_namespace WHERE nspname = $1", [schema]).rows ==
               []
    end
  end

  defp made(admin, schema) do
    Postgrex.query!(admin, "SELECT rolname::text FROM pg_roles WHERE rolname LIKE $1", [
      schema <> "\\_%"
    ]).rows
    |> List.flatten()
  end

  defp database, do: Repo.config()[:database]

  # The binding's roles, each with the CONNECT the managing role granted it (D-189): a superuser's
  # REVOKE acts as the database's owner, so it takes the managing role's grant option back with
  # CASCADE, which takes what the managing role granted with it; then the roles go.
  defp dropped(admin, schema, managing) do
    Postgrex.query!(
      admin,
      "REVOKE CREATE, CONNECT ON DATABASE #{database()} FROM #{managing} CASCADE",
      []
    )

    for role <- made(admin, schema), do: Postgrex.query!(admin, ~s|DROP ROLE "#{role}"|, [])
  end

  defp password, do: Binding.new_password()
end
