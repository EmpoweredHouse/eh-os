defmodule Ehos.TemplateRoleBindingsMissedTest do
  # D-161, rule 3, and #1338: a deployment whose role bindings from its template the database failed
  # to give is still the deployment that was made, and the poller gives them later. A trigger on the
  # environment's row stands for the database's failure: it is DDL, which locks the table until the
  # test ends, so the module runs alone.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Resources
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-161"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, _version, _outcome} = Applications.submit_manifest(admin, File.read!(@v2))

    {:ok, template} =
      Templates.create(admin, %{"name" => "previews-#{System.unique_integer([:positive])}"})

    {:ok, _} = Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    clerk = person_fixture()

    {:ok, _entry} =
      TemplateEntries.set_role_entry(admin, "ledger", template.name, clerk.id, "ledger.clerk")

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => template.name
      })

    %{admin: admin, clerk: clerk, environment: environment}
  end

  test "a deployment whose role bindings the database failed to give is made, written, and logged",
       c do
    failing_give!(c.environment)

    log =
      capture_log(fn ->
        assert {:ok, %Deployment{state: state}} =
                 Deployments.deploy(c.admin, c.environment, @image, File.read!(@v2))

        assert state in [:activating, :pending]
      end)

    assert log =~ "a deployment's role_bindings from its template were not given: Postgrex.Error"
    assert bindings(c.environment) == []

    assert %Environment{template_role_bindings_at: nil} =
             Repo.get!(Environment, c.environment.id)
  end

  test "the poller's pass gives them once the version has been in force for pending_after", c do
    failing_give!(c.environment)
    _log = capture_log(fn -> deploy(c) end)
    Repo.query!("DROP TRIGGER fail_give ON environments")

    assert Deployments.give_missed_role_bindings(pending_after: 60_000) == []
    assert bindings(c.environment) == []

    assert [%RoleBinding{} = bound] = Deployments.give_missed_role_bindings(pending_after: 0)
    assert {bound.principal_id, bound.role} == {c.clerk.id, "ledger.clerk"}
    assert bindings(c.environment) == [bound]

    assert [%Event{outcome: :allowed, actor_id: nil}] =
             Repo.all(
               from e in Event,
                 where:
                   e.action == "role_binding.bind_from_template" and
                     e.environment_id == ^c.environment.id
             )

    assert Deployments.give_missed_role_bindings(pending_after: 0) == []
  end

  test "the poller's pass gives nothing where a deployment gave them, or where none is in force",
       c do
    assert Deployments.give_missed_role_bindings(pending_after: 0) == []

    deploy(c)
    assert [%RoleBinding{}] = bindings(c.environment)
    assert Deployments.give_missed_role_bindings(pending_after: 0) == []
  end

  defp deploy(c),
    do: {:ok, _deployment} = Deployments.deploy(c.admin, c.environment, @image, File.read!(@v2))

  defp bindings(environment),
    do: Repo.all(from b in RoleBinding, where: b.environment_id == ^environment.id)

  # The environment's mark cannot be set, so the give's transaction fails as a database error.
  defp failing_give!(%Environment{id: id}) do
    Repo.query!("""
    CREATE FUNCTION pg_temp.fail_give() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'the give failed';
    END
    $$
    """)

    Repo.query!("""
    CREATE TRIGGER fail_give BEFORE UPDATE OF template_role_bindings_at ON environments
    FOR EACH ROW WHEN (NEW.id = '#{id}' AND NEW.template_role_bindings_at IS NOT NULL)
    EXECUTE FUNCTION pg_temp.fail_give()
    """)
  end
end
