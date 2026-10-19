defmodule Ehos.EnvironmentsOfApplicationTest do
  # D-98, #647: an ephemeral environment belongs to one application. A binding for the whole
  # application, or the platform, reaches every environment, so whatever lists environments in an
  # application's name leaves out another application's previews: its overview, the tabs of its
  # page, where its logs are read, the role-binding scopes offered for it, and a review there.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.People.Agreements
  alias Ehos.Resources
  alias Ehos.RoleBindings
  alias Ehos.Secrets
  alias Ehos.Telemetry

  @moduletag evidence: "D-98"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    scope = Scope.for_person(administrator)

    submit_manifest!(administrator)
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), "ledger"))
    taxvision = Applications.get_application_by_name("taxvision")
    ledger = Applications.get_application_by_name("ledger")

    {:ok, template} =
      Templates.create(scope, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    [own, theirs] =
      for application <- [taxvision, ledger] do
        environment = environment_fixture()
        expires = DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)

        Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
          set: [application_id: application.id, expires_at: expires, template_id: template.id]
        )

        Repo.reload!(environment)
      end

    %{
      scope: scope,
      taxvision: taxvision,
      ledger: ledger,
      ledger_version: version,
      shared: environment_fixture(%{type: "production"}),
      unowned: environment_fixture(),
      own: own,
      theirs: theirs
    }
  end

  defp ids(environments), do: Enum.map(environments, & &1.id)

  test "of_application?/2 is true of an application's own and of an unowned environment", c do
    assert Environments.of_application?(c.own, c.taxvision.id)
    assert Environments.of_application?(c.shared, c.taxvision.id)
    assert Environments.of_application?(c.unowned, c.taxvision.id)
    refute Environments.of_application?(c.theirs, c.taxvision.id)
  end

  test "each application's overview lists its own previews, never the other's", c do
    for {application, own, theirs} <- [
          {c.taxvision, c.own, c.theirs},
          {c.ledger, c.theirs, c.own}
        ] do
      {:ok, %{environments: rows}} = Applications.overview(c.scope, application)
      listed = Enum.map(rows, & &1.id)

      assert own.id in listed
      assert c.shared.id in listed
      assert c.unowned.id in listed
      refute theirs.id in listed
    end
  end

  test "the application's page offers no tab of another application's preview", c do
    listed = ids(Deployments.visible_environments(c.scope, c.taxvision))

    assert c.own.id in listed
    refute c.theirs.id in listed
  end

  test "its logs are offered in no other application's preview", c do
    listed = ids(Telemetry.readable_environments(c.scope, c.taxvision))

    assert c.own.id in listed
    refute c.theirs.id in listed
  end

  test "no binding scope is offered for an application in another's preview", c do
    scopes = Enum.map(RoleBindings.scope_options(c.scope), &elem(&1, 1))

    assert {:application, c.taxvision.id, c.own.id} in scopes
    refute {:application, c.taxvision.id, c.theirs.id} in scopes
    assert {:application, c.ledger.id, c.theirs.id} in scopes
  end

  test "a version is not reviewed in another application's preview, as it is not activated", c do
    assert {:error, :not_its_environment} =
             Applications.review(c.scope, c.ledger, c.ledger_version.id, c.own.id)

    assert {:error, :not_its_environment} =
             Applications.review_named(c.scope, "ledger", c.ledger_version.digest, c.own.name)

    assert [%{reason: "not_its_environment"} | _] =
             Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "manifest.review" and e.outcome == :refused
             )

    assert {:ok, _preview} =
             Applications.review(c.scope, c.ledger, c.ledger_version.id, c.theirs.id)
  end

  # Not only the platform's administrator: a binding for the whole application reaches every
  # environment too (`Ehos.Authority.contains?/2`).
  test "someone bound for the whole application sees none of another's previews", c do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator", {:application, c.taxvision.id})
    scope = Scope.for_person(registrar)

    {:ok, %{environments: rows}} = Applications.overview(scope, c.taxvision)
    refute c.theirs.id in Enum.map(rows, & &1.id)
    refute c.theirs.id in ids(Deployments.visible_environments(scope, c.taxvision))
  end

  # #654: what goes by an environment's name holds the same line as what lists environments.
  describe "by name, another application's preview is none of this one's (#654)" do
    test "no binding is made for an application in another's preview", c do
      grace = person_fixture()

      assert {:error, :not_its_environment} =
               RoleBindings.bind(
                 c.scope,
                 grace.id,
                 "ehos.log_reader",
                 {:application, c.taxvision.id, c.theirs.id}
               )

      # By name it is a name that is none, so naming one tells nothing of whether it exists.
      assert RoleBindings.bind_named(
               c.scope,
               grace.id,
               "ehos.log_reader",
               "taxvision",
               c.theirs.name
             ) ==
               RoleBindings.bind_named(
                 c.scope,
                 grace.id,
                 "ehos.log_reader",
                 "taxvision",
                 "nothing"
               )

      manager = person_fixture()
      bind_role(manager, "ehos.application_administrator", {:application, c.taxvision.id})

      assert {:error, :forbidden} =
               RoleBindings.bind_named(
                 Scope.for_person(manager),
                 grace.id,
                 "ehos.log_reader",
                 "taxvision",
                 c.theirs.name
               )

      assert [] =
               Repo.all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^grace.id)

      assert {:ok, _binding} =
               RoleBindings.bind(
                 c.scope,
                 grace.id,
                 "ehos.log_reader",
                 {:application, c.taxvision.id, c.own.id}
               )
    end

    test "its deployments' history and its logs are not found there", c do
      assert Deployments.history_named(c.scope, "taxvision", c.theirs.name) ==
               {:error, :not_found}

      assert {:ok, _history} = Deployments.history_named(c.scope, "taxvision", c.own.name)

      assert Telemetry.read(c.scope, {"taxvision", c.theirs.name}, %{}) == {:error, :not_found}
    end

    test "no resource of the application is bound there", c do
      resource = Ehos.ResourcesFixtures.resource_fixture(serves: :non_production)

      assert {:error, :not_its_environment} =
               Resources.bind_application(c.scope, c.theirs, c.taxvision, resource)

      assert {:ok, _binding} =
               Resources.bind_application(c.scope, c.own, c.taxvision, resource)
    end

    test "no people agreement is decided there, named by its id either", c do
      assert Agreements.agree(c.scope, c.taxvision.id, c.theirs.id) ==
               {:error, :not_found}
    end

    test "its secrets are not listed there, as none is set there", c do
      assert Secrets.list(c.scope, "taxvision", {:environment, c.theirs.name}) ==
               {:error, :not_its_environment}
    end
  end
end
