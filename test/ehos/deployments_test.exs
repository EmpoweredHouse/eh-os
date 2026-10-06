defmodule Ehos.DeploymentsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments

  @moduletag evidence: "D-52"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    production = environment_fixture(%{type: "production"})

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = Applications.activate(admin, version, production)

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    %{
      admin: admin,
      operator: Scope.for_person(operator),
      production: production,
      in_force: version
    }
  end

  defp v2, do: @v2 |> File.read!() |> Jason.decode!()

  defp preview(scope, environment, document),
    do: Deployments.preview(scope, environment, Jason.encode!(document))

  defp refusals do
    Repo.all(from e in Event, where: e.action == "deployment.preview", order_by: e.occurred_at)
  end

  describe "who may preview a deployment" do
    test "someone who holds ehos.application.deploy nowhere near the environment is refused before the document is read, and it is recorded",
         c do
      stranger = person_fixture()
      staging = environment_fixture()

      bind_role(
        stranger,
        "ehos.application_administrator",
        {:application, c.in_force.application_id, staging.id}
      )

      for scope <- [Scope.for_person(person_fixture()), Scope.for_person(stranger), nil] do
        assert Deployments.preview(scope, c.production, "not a manifest") == {:error, :forbidden}
      end

      assert [_, _, _] = events = refusals()

      for event <- events do
        assert %Event{outcome: :refused, reason: "forbidden"} = event
        assert event.capability == "ehos.application.deploy"
        assert event.details == %{"environment" => c.production.name}
      end
    end

    test "someone who may deploy one application is refused another, and it is recorded with what they asked for",
         c do
      owner = person_fixture()

      bind_role(
        owner,
        "ehos.application_administrator",
        {:application, c.in_force.application_id}
      )

      other = rename_v2(v2(), "payroll")
      assert preview(Scope.for_person(owner), c.production, other) == {:error, :forbidden}

      assert [event] = refusals()
      assert event.application_id == nil
      assert event.details["application"] == "payroll"
      assert event.details["digest"] =~ "sha256:"

      assert {:ok, _preview} = preview(Scope.for_person(owner), c.production, v2())
    end

    test "a refused document gives its reasons, and only a v2 can be deployed", c do
      assert {:error, ["health: is required"]} =
               preview(c.admin, c.production, Map.delete(v2(), "health"))

      assert {:error, [reason]} = Deployments.preview(c.admin, c.production, File.read!(@v1))
      assert reason =~ "a deployment needs an ehos.manifest/v2"
      assert refusals() == []
    end
  end

  describe "what the authority adds or loses" do
    test "nothing, for a manifest whose authority digest is the one in force, which needs deploy alone",
         c do
      assert {:ok, preview} = preview(c.operator, c.production, v2())

      assert preview.application == "ledger"
      assert preview.known
      assert preview.in_force == c.in_force.digest
      assert preview.authority == "unchanged"
      assert preview.authority_digest == c.in_force.authority_digest
      assert preview.diff == Applications.diff(nil, %{"capabilities" => [], "roles" => []})
      assert preview.register == %{needed: false, held: false}
      refute Enum.any?(preview.refusals, &(&1 =~ "ehos.application.register"))
    end

    @tag evidence: "D-76"
    test "nothing, for a manifest that changes only a capability's process or its contracts, which needs deploy alone",
         c do
      changed =
        v2()
        |> put_in(["offers", "capabilities", Access.at(0), "process"], "ledger")
        |> update_in(["offers", "capabilities", Access.at(1)], &Map.delete(&1, "process"))
        |> Map.put("contracts", [
          %{"name" => "ledger.entries", "version" => "3a084adae5da", "digest" => "sha256:0"}
        ])

      assert {:ok, preview} = preview(c.operator, c.production, changed)

      refute preview.digest == c.in_force.digest
      assert preview.authority == "unchanged"
      assert preview.register == %{needed: false, held: false}
      refute Enum.any?(preview.refusals, &(&1 =~ "ehos.application.register"))
    end

    # A governance plane still on D-52's rules during a rollout can store a version after the
    # migration has recomputed the column: its stored authority digest decides nothing.
    @tag evidence: "D-76"
    test "nothing, for a version in force whose stored authority digest was written under older rules",
         c do
      Repo.update_all(
        from(v in Applications.ManifestVersion, where: v.id == ^c.in_force.id),
        set: [authority_digest: "sha256:written-under-d52"]
      )

      assert {:ok, preview} = preview(c.operator, c.production, v2())

      assert preview.authority == "unchanged"
      assert preview.register == %{needed: false, held: false}
    end

    @tag evidence: "D-10"
    test "a role that grows is shown, and without ehos.application.register the deployment would be refused",
         c do
      grown =
        put_in(v2(), ["offers", "roles", Access.at(1), "capabilities"], [
          "ledger.flag_entry",
          "ledger.record_entry"
        ])

      assert {:ok, preview} = preview(c.operator, c.production, grown)

      assert preview.authority == "changed"
      assert preview.diff.roles_grown == [{"ledger.clerk", ["ledger.flag_entry"]}]
      assert preview.register == %{needed: true, held: false}

      assert ("it puts another authority in force in #{c.production.name}, which also needs " <>
                "ehos.application.register there") in preview.refusals

      assert {:ok, %{register: %{needed: true, held: true}} = allowed} =
               preview(c.admin, c.production, grown)

      refute Enum.any?(allowed.refusals, &(&1 =~ "ehos.application.register"))
    end

    test "everything, for an application EHOS does not know yet", c do
      assert {:ok, preview} = preview(c.admin, c.production, rename_v2(v2(), "payroll"))

      refute preview.known
      assert preview.in_force == nil
      assert preview.authority == "changed"
      assert preview.diff.roles_added == ["payroll.auditor", "payroll.clerk"]
      assert preview.register == %{needed: true, held: true}
      assert Applications.get_application_by_name("payroll") == nil
    end
  end

  describe "which need binds to what" do
    @tag evidence: "FM-28"
    test "a database no resource of the environment's binds is refused, before anything is decided",
         c do
      assert {:ok, preview} = preview(c.admin, c.production, v2())

      assert [
               %{
                 need: "database",
                 asks: %{engine: "postgres", version: ">= 16"},
                 binding: binding
               }
             ] =
               preview.needs

      assert binding ==
               {:refused, "#{c.production.name} has no resource bound for a postgres database"}

      assert preview.refusals == [
               "needs.database: #{c.production.name} has no resource bound for a postgres database"
             ]
    end

    @tag evidence: "D-54"
    test "a database is bound to the environment's default, with the schema a deployment would get",
         c do
      resource = resource_fixture(version: 18)
      default_binding_fixture(c.production, resource)

      assert {:ok, preview} = preview(c.admin, c.production, v2())

      schema = Ehos.Resources.schema_name("ledger", c.production.name)

      assert [%{binding: {:bound, bound}}] = preview.needs
      assert bound == "#{resource.name}, PostgreSQL 18, schema #{schema}"
      assert preview.refusals == []
    end

    @tag evidence: "FM-28"
    test "a database the bound resource does not run the version of is refused", c do
      resource = resource_fixture(version: 18)
      default_binding_fixture(c.production, resource)
      document = put_in(v2(), ["needs", "database", "version"], ">= 99")

      assert {:ok, preview} = preview(c.admin, c.production, document)

      assert preview.refusals == [
               "needs.database: #{resource.name}, bound in #{c.production.name}, runs " <>
                 "PostgreSQL 18, and the manifest asks for >= 99"
             ]
    end

    @tag evidence: "D-57"
    test "a database bound across the line is refused, whatever put the binding there", c do
      resource = resource_fixture(serves: :non_production)
      default_binding_fixture(c.production, resource)

      assert {:ok, preview} = preview(c.admin, c.production, v2())

      assert preview.refusals == [
               "needs.database: #{resource.name}, bound in #{c.production.name}, does not " <>
                 "serve production environments"
             ]
    end

    test "a database whose schema's name would be another binding's, or too long, is refused",
         c do
      default_binding_fixture(c.production, resource_fixture())
      schema = Ehos.Resources.schema_name("ledger", c.production.name)

      Repo.insert!(%Ehos.Resources.Binding{
        environment_id: environment_fixture(%{type: "production"}).id,
        kind: "postgres",
        resource_id: resource_fixture().id,
        application_id: Repo.insert!(%Ehos.Applications.Application{name: "other"}).id,
        schema: schema
      })

      assert {:ok, preview} = preview(c.admin, c.production, v2())
      assert preview.refusals == ["needs.database: the schema #{schema} is another binding's"]

      long = environment_fixture(%{type: "production", name: String.duplicate("p", 54)})
      default_binding_fixture(long, resource_fixture())

      assert {:ok, preview} = preview(c.admin, long, v2())
      assert [refusal] = preview.refusals
      assert refusal =~ "is longer than 57 characters"
    end

    test "a database is refused when its schema would be too long in another environment", c do
      default_binding_fixture(c.production, resource_fixture(version: 18))
      long = environment_fixture(%{type: "ephemeral", name: String.duplicate("e", 51)})

      assert {:ok, preview} = preview(c.admin, c.production, v2())

      assert preview.refusals == [
               "needs.database: its schema would be longer than 57 characters in #{long.name}"
             ]
    end

    # Under D-54 `pg` in `database` was `pg_database`, a name PostgreSQL reserves (D-63).
    test "a database never gets a schema's name PostgreSQL reserves", c do
      database = environment_fixture(%{type: "production", name: "database"})
      default_binding_fixture(database, resource_fixture())

      assert {:ok, preview} = preview(c.admin, database, rename_v2(v2(), "pg"))
      assert preview.refusals == []
      assert [%{binding: {:bound, bound}}] = preview.needs
      assert bound =~ "schema ehos_pg_database"
    end

    test "a workload that needs nothing has nothing to bind, and nothing refuses it", c do
      assert {:ok, preview} = preview(c.admin, c.production, Map.delete(v2(), "needs"))

      assert preview.needs == []
      assert preview.refusals == []
    end
  end

  # The same offers under another application's namespace.
  defp rename_v2(document, name) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    document
    |> Map.put("application", name)
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles ->
      Enum.map(roles, fn role ->
        %{
          role
          | "name" => rename.(role["name"]),
            "capabilities" => Enum.map(role["capabilities"], rename)
        }
      end)
    end)
  end
end
