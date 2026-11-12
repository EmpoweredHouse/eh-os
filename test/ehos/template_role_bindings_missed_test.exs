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

    c = %{admin: admin, clerk: clerk, template: template}
    Map.put(c, :environment, ephemeral(c))
  end

  test "a deployment whose role bindings the database failed to give is made, written, and logged",
       c do
    failing_give!(c.environment, "lock_not_available")
    expect(ClusterMock, :apply_deployment, fn _spec -> :ok end)

    log =
      capture_log(fn ->
        assert {:ok, %Deployment{state: :activating}} =
                 Deployments.deploy(c.admin, c.environment, @image, File.read!(@v2))
      end)

    assert log =~
             "the role_bindings from a template were not given to #{c.environment.id}: lock_not_available"

    assert bindings(c.environment) == []

    assert %Environment{template_role_bindings_at: nil} =
             Repo.get!(Environment, c.environment.id)
  end

  test "a give that fails for a defect, not a timeout, still raises", c do
    failing_give!(c.environment, "check_violation")

    assert_raise Postgrex.Error, ~r/check_violation/, fn ->
      Deployments.deploy(c.admin, c.environment, @image, File.read!(@v2))
    end
  end

  test "the poller's pass gives them once the version has been in force for pending_after", c do
    failing_give!(c.environment, "lock_not_available")
    _log = capture_log(fn -> deploy(c, c.environment) end)
    Repo.query!("DROP TRIGGER fail_give ON environments")
    stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

    assert Deployments.give_missed_role_bindings(pending_after: 60_000) == []
    assert bindings(c.environment) == []

    assert {:ok, _moved} = Ehos.Deployments.Poller.pass(pending_after: 0)
    assert [%RoleBinding{} = bound] = bindings(c.environment)
    assert {bound.principal_id, bound.role} == {c.clerk.id, "ledger.clerk"}

    assert [%Event{outcome: :allowed, actor_id: nil}] =
             Repo.all(
               from e in Event,
                 where:
                   e.action == "role_binding.bind_from_template" and
                     e.environment_id == ^c.environment.id
             )

    assert Deployments.give_missed_role_bindings(pending_after: 0) == []
  end

  test "an environment whose give keeps failing leaves the others theirs", c do
    other = ephemeral(c)
    failing_give!(c.environment, "lock_not_available")
    failing_give!(other, "lock_not_available", "fail_other")

    _log =
      capture_log(fn ->
        deploy(c, c.environment)
        deploy(c, other)
      end)

    Repo.query!("DROP TRIGGER fail_other ON environments")

    log =
      capture_log(fn ->
        assert [%RoleBinding{environment_id: given}] =
                 Deployments.give_missed_role_bindings(pending_after: 0)

        assert given == other.id
      end)

    assert log =~ "not given to #{c.environment.id}: lock_not_available"
  end

  test "on the poller's pass, a defect in one environment's give is logged and leaves the others theirs",
       c do
    other = ephemeral(c)
    failing_give!(c.environment, "lock_not_available")
    failing_give!(other, "lock_not_available", "fail_other")

    _log =
      capture_log(fn ->
        deploy(c, c.environment)
        deploy(c, other)
      end)

    Repo.query!("DROP TRIGGER fail_other ON environments")
    Repo.query!("DROP TRIGGER fail_give ON environments")
    failing_give!(c.environment, "check_violation", "fail_give_defect")

    log =
      capture_log(fn ->
        assert [%RoleBinding{environment_id: given}] =
                 Deployments.give_missed_role_bindings(pending_after: 0)

        assert given == other.id
      end)

    assert log =~ "not given to #{c.environment.id}: Postgrex.Error"
  end

  test "the poller's pass gives nothing where a deployment gave them, or where none is in force",
       c do
    assert Deployments.give_missed_role_bindings(pending_after: 0) == []

    deploy(c, c.environment)
    assert [%RoleBinding{}] = bindings(c.environment)
    assert Deployments.give_missed_role_bindings(pending_after: 0) == []
  end

  defp deploy(c, environment),
    do: {:ok, _deployment} = Deployments.deploy(c.admin, environment, @image, File.read!(@v2))

  defp ephemeral(c) do
    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => c.template.name
      })

    environment
  end

  defp bindings(environment),
    do: Repo.all(from b in RoleBinding, where: b.environment_id == ^environment.id)

  # The environment's mark cannot be set: the give's transaction fails with the database's `code`.
  defp failing_give!(%Environment{id: id}, code, name \\ "fail_give") do
    Repo.query!("""
    CREATE OR REPLACE FUNCTION pg_temp.#{name}() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'the give failed' USING ERRCODE = '#{code}';
    END
    $$
    """)

    Repo.query!("""
    CREATE TRIGGER #{name} BEFORE UPDATE OF template_role_bindings_at ON environments
    FOR EACH ROW WHEN (NEW.id = '#{id}' AND NEW.template_role_bindings_at IS NOT NULL)
    EXECUTE FUNCTION pg_temp.#{name}()
    """)
  end
end
