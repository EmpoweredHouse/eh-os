defmodule Ehos.Operator.ProvisionTransactionTest do
  # D-170: the provisioning's own transaction, as the Job runs it: outside the sandbox, on a
  # connection that acts as a managing role of the test's own, so what it makes is committed, and
  # dropped when the test ends. Not async: granting CREATE on the database locks its row in
  # pg_database, which every sandboxed test of Ehos.Operator.ProvisionTest holds until it ends.
  use ExUnit.Case, async: false

  alias Ehos.Operator.{Binding, Provision}
  alias Ehos.Repo

  @moduletag evidence: "D-170"

  describe "the Job's transaction" do
    setup do
      config = Repo.config() |> Keyword.take([:hostname, :port, :database, :username, :password])
      suffix = System.unique_integer([:positive])
      managing = "provision_tx_#{suffix}"
      application = "tx#{suffix}"
      schema = "ehos_#{application}_stand_in"
      {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))
      Postgrex.query!(admin, "CREATE ROLE #{managing} NOLOGIN CREATEROLE", [])
      Postgrex.query!(admin, "GRANT CREATE ON DATABASE #{database()} TO #{managing}", [])

      on_exit(fn ->
        {:ok, admin} = Postgrex.start_link(Keyword.merge(config, pool_size: 1))

        for sql <- [
              "DROP SCHEMA IF EXISTS #{schema}",
              "DROP ROLE IF EXISTS #{schema}_owner, #{schema}_app, #{schema}_read, #{schema}_write",
              "REVOKE CREATE ON DATABASE #{database()} FROM #{managing}",
              "DROP ROLE IF EXISTS #{managing}"
            ],
            do: Postgrex.query!(admin, sql, [])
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

      %{admin: admin, conn: conn, request: request, schema: schema}
    end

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

  defp made(admin, schema) do
    Postgrex.query!(admin, "SELECT rolname::text FROM pg_roles WHERE rolname LIKE $1", [
      schema <> "\\_%"
    ]).rows
    |> List.flatten()
  end

  defp database, do: Repo.config()[:database]

  defp password, do: Binding.new_password()
end
