defmodule Ehos.DeploymentRoomTest do
  # D-143's Confirmation, "The check at deploy" (#1006): a deployment whose environment's quota has
  # no room for the steady state with one more pod, or whose container the limits refuse, is
  # refused before any EhosDeployment is written, and recorded; one that fits is written. The
  # environments of these tests are ephemeral ones of no application, with the chart's ephemeral
  # quota: 1Gi of memory requested, 2Gi of limits, a container at most 1Gi.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.OpenBao
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Manifest
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Quotas, SettingsImpl, SettingsMock, Template}

  @moduletag evidence: "D-143"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    environment = environment_fixture()
    default_binding_fixture(environment, resource_fixture(serves: :non_production))

    mock_apply_application_ok()
    mock_apply_deployment_ok()

    %{admin: Scope.for_person(administrator), environment: environment}
  end

  defp manifest(compute, name \\ "ledger") do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
    |> then(&if(compute, do: put_in(&1, ["needs", "compute"], compute), else: &1))
    |> Jason.encode!()
  end

  defp refused do
    Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)
  end

  test "a deployment that fits is written, its spec carrying what it asks for", c do
    assert {:ok, deployment} =
             Deployments.deploy(c.admin, c.environment, @image, manifest(%{"memory" => "512Mi"}))

    assert deployment.spec["compute"] == %{"memory" => "512Mi"}
  end

  test "one whose pod with room for a second does not fit the quota is refused, recorded and previewed",
       c do
    document = manifest(%{"memory" => "1Gi"})

    {:ok, preview} = Deployments.preview(c.admin, c.environment, document)

    reason =
      "requests.memory: the applications in #{c.environment.name} with this one, and room for " <>
        "one rollout, need 2Gi; the quota of #{c.environment.name}, the installation's for " <>
        "ephemeral environments, holds 1Gi"

    # #1524: the last sentence says how to make room. The environment has no environment template,
    # and its quota is the installation's for ephemeral environments.
    make_room =
      "to make room, ask someone who holds ehos.environment.manage for an environment template " <>
        "with more room, then make a new ephemeral environment from it, since " <>
        "#{c.environment.name} keeps the quota it was made with; or ask for less in needs.compute"

    assert preview.refusals == [reason, make_room]

    assert Deployments.deploy(c.admin, c.environment, @image, document) == {:error, :no_room}
    assert Repo.aggregate(Deployment, :count) == 0
    assert [event] = refused()
    assert event.reason == "no_room"
    assert event.details["room"] == [reason, make_room]
  end

  test "one refused in an ephemeral environment made from an environment template names it", c do
    template = Repo.insert!(%Template{name: "sandbox-#{System.unique_integer([:positive])}"})

    environment =
      c.environment |> Ecto.Changeset.change(template_id: template.id) |> Repo.update!()

    {:ok, preview} = Deployments.preview(c.admin, environment, manifest(%{"memory" => "1Gi"}))

    assert List.last(preview.refusals) ==
             "to make room, ask someone who holds ehos.environment.manage for an environment " <>
               "template with more room than #{template.name}, then make a new ephemeral " <>
               "environment from it, since #{environment.name} keeps the quota it was made " <>
               "with; or ask for less in needs.compute"
  end

  test "one that needs more than the ephemeral ceiling asks the installation administrator first",
       c do
    mock_ephemeral(
      ceiling: Map.put(SettingsImpl.ephemeral().ceiling, "requests.memory", "1536Mi")
    )

    {:ok, preview} =
      Deployments.preview(c.admin, c.environment, manifest(%{"memory" => "1Gi"}))

    assert List.last(preview.refusals) ==
             "to make room, ask the installation administrator to raise " <>
               "environments.ephemeral.ceiling in the Helm chart for requests.memory; then ask " <>
               "someone who holds ehos.environment.manage for an environment template with " <>
               "more room, then make a new ephemeral environment from it, since " <>
               "#{c.environment.name} keeps the quota it was made with; or ask for less in " <>
               "needs.compute"
  end

  test "one whose container is above the most the limits allow one is refused, saying so", c do
    document = manifest(%{"memory" => "2Gi"})
    {:ok, preview} = Deployments.preview(c.admin, c.environment, document)

    assert ("needs.compute in #{c.environment.name}: memory 2Gi is more than the most one " <>
              "container may have there, 1Gi") in preview.refusals

    assert List.last(preview.refusals) =~ ~r/^to make room, .* or ask for less in needs.compute$/

    assert Deployments.deploy(c.admin, c.environment, @image, document) == {:error, :no_room}
  end

  test "the applications in force there are counted, so a second that fits alone is refused", c do
    assert {:ok, _first} =
             Deployments.deploy(c.admin, c.environment, @image, manifest(%{"memory" => "400Mi"}))

    second = manifest(%{"memory" => "400Mi"}, "billing")

    assert Deployments.deploy(c.admin, c.environment, @image, second) == {:error, :no_room}
    assert [event] = refused()
    assert [reason, "to make room, " <> _how] = event.details["room"]
    assert reason =~ "requests.memory: the applications in #{c.environment.name} with this one"
    assert reason =~ "need 1200Mi"

    # A new version of the first replaces it rather than adding to it.
    assert {:ok, _again} =
             Deployments.deploy(c.admin, c.environment, @image, manifest(%{"memory" => "400Mi"}))
  end

  # #1006's review: of the application's own deployments in force, whichever runs is replaced, so the
  # largest is what the rollout needs room beside.
  test "of the application's own deployments in force, the largest is counted for the rollout",
       c do
    small = manifest(%{"memory" => "256Mi"})
    {:ok, first} = Deployments.deploy(c.admin, c.environment, @image, small)
    {:ok, second} = Deployments.deploy(c.admin, c.environment, @image, small)

    assert Repo.reload!(first).state in Deployment.in_force()
    assert Repo.reload!(second).state in Deployment.in_force()

    # The older one asked for more, and may be the one running.
    Repo.update_all(from(d in Deployment, where: d.id == ^first.id),
      set: [spec: put_in(first.spec, ["compute"], %{"memory" => "900Mi"})]
    )

    assert Deployments.deploy(c.admin, c.environment, @image, small) == {:error, :no_room}

    # The application's history says why, as the refusal's record does (#1007's review).
    application = Applications.get_application_by_name("ledger")

    {:ok, history} = Deployments.history(c.admin, application, c.environment)
    assert [%{kind: :refused, why: why} | _] = history.before

    assert why =~ "requests.memory: the applications in #{c.environment.name} with this one"
  end

  # #1006's second review: another application's several deployments in force count at the largest.
  test "of another application's deployments in force, the largest is counted", c do
    {:ok, first} =
      Deployments.deploy(c.admin, c.environment, @image, manifest(%{"memory" => "256Mi"}))

    {:ok, _second} =
      Deployments.deploy(c.admin, c.environment, @image, manifest(%{"memory" => "256Mi"}))

    Repo.update_all(from(d in Deployment, where: d.id == ^first.id),
      set: [spec: put_in(first.spec, ["compute"], %{"memory" => "600Mi"})]
    )

    # 600Mi of ledger's, 256Mi of billing's, and room for ledger's 600Mi again: 1456Mi.
    assert Deployments.deploy(
             c.admin,
             c.environment,
             @image,
             manifest(%{"memory" => "256Mi"}, "billing")
           ) ==
             {:error, :no_room}
  end

  # #1006's review: refused for room before OpenBao is asked for the secrets.
  test "one that cannot fit is refused for room before its secrets are resolved", c do
    # OpenBao answers, and the secret has no value: once it was refused as unresolved.
    stub_openbao()

    document =
      %{"memory" => "1Gi"}
      |> manifest()
      |> Jason.decode!()
      |> put_in(["needs", "secrets"], [%{"name" => "api_token"}])
      |> Jason.encode!()

    assert Deployments.deploy(c.admin, c.environment, @image, document) == {:error, :no_room}
  end

  test "a deployment that names no compute counts at the limits' defaults", c do
    for name <- ~w(ledger billing lending) do
      assert {:ok, _} = Deployments.deploy(c.admin, c.environment, @image, manifest(nil, name))
    end

    # Three pods of 256Mi and room for a fourth fill 1Gi; a fourth application does not fit.
    assert Deployments.deploy(c.admin, c.environment, @image, manifest(nil, "payroll")) ==
             {:error, :no_room}
  end

  test "production's quota is the chart's, and a promotion's check is refused as a deployment is",
       c do
    mock_quotas(quota: %{"requests.memory" => "768Mi"})

    production = environment_fixture(%{type: "production"})
    {:ok, parsed} = Manifest.parse(manifest(%{"memory" => "512Mi"}))

    {:ok, version, :created} =
      Applications.submit_manifest(c.admin, manifest(%{"memory" => "512Mi"}))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    assert Deployments.refusals(production, application, parsed) == [
             "needs.database: #{production.name} has no resource bound for a postgres database",
             "requests.memory: the applications in #{production.name} with this one, and room " <>
               "for one rollout, need 1Gi; the quota of #{production.name}, the installation's " <>
               "for every environment that is not ephemeral, holds 768Mi",
             "to make room, ask someone who holds ehos.environment.manage to raise the quota of " <>
               "#{production.name} with ehosctl env quota set or on its page in the console; or " <>
               "ask for less in needs.compute"
           ]
  end

  test "one above the limits of an environment that is not ephemeral asks for its limits", c do
    production = environment_fixture(%{type: "production"})
    {:ok, parsed} = Manifest.parse(manifest(%{"memory" => "3Gi"}))

    {:ok, version, :created} =
      Applications.submit_manifest(c.admin, manifest(%{"memory" => "3Gi"}))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    # 3Gi is above the chart's 2Gi for one container, and two pods, 6Gi, are above the 4Gi of
    # requests.memory that the quota and the ceiling hold.
    assert List.last(Deployments.refusals(production, application, parsed)) ==
             "to make room, ask the installation administrator to raise environments.ceiling " <>
               "in the Helm chart for requests.memory; then ask someone who holds " <>
               "ehos.environment.manage to raise the quota and the limits of " <>
               "#{production.name} with ehosctl env quota set or on its page in the console; " <>
               "or ask for less in needs.compute"
  end

  test "one short only of pods is not told to ask for less", c do
    mock_quotas(quota: %{"pods" => "1"})

    production = environment_fixture(%{type: "production"})
    {:ok, parsed} = Manifest.parse(manifest(%{"memory" => "256Mi"}))

    {:ok, version, :created} =
      Applications.submit_manifest(c.admin, manifest(%{"memory" => "256Mi"}))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    assert List.last(Deployments.refusals(production, application, parsed)) ==
             "to make room, ask someone who holds ehos.environment.manage to raise the quota " <>
               "of #{production.name} with ehosctl env quota set or on its page in the console"
  end

  # D-143's Confirmation, "A lowered ceiling" (#1013): a deployment that fits the quota as set but
  # not a ceiling the chart lowered under it is refused, and the reason names the ceiling.
  test "a ceiling lowered under an environment's own quota narrows what its next deployment may use",
       c do
    production =
      %{type: "production"}
      |> environment_fixture()
      |> Ecto.Changeset.change(quota: %{"requests.memory" => "2Gi"})
      |> Repo.update!()

    mock_quotas(ceiling: Map.put(Quotas.settings().quota, "requests.memory", "768Mi"))

    {:ok, parsed} = Manifest.parse(manifest(%{"memory" => "512Mi"}))

    {:ok, version, :created} =
      Applications.submit_manifest(c.admin, manifest(%{"memory" => "512Mi"}))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    assert Deployments.refusals(production, application, parsed) == [
             "needs.database: #{production.name} has no resource bound for a postgres database",
             "requests.memory: the applications in #{production.name} with this one, and room " <>
               "for one rollout, need 1Gi; the quota of #{production.name}, its own, held to " <>
               "the installation's ceiling, holds 768Mi",
             "to make room, ask the installation administrator to raise environments.ceiling " <>
               "in the Helm chart for requests.memory; then ask someone who holds " <>
               "ehos.environment.manage to raise the quota of #{production.name} with ehosctl " <>
               "env quota set or on its page in the console; or ask for less in needs.compute"
           ]
  end

  # Production's quota settings, with `over` in place of what it names.
  defp mock_quotas(over),
    do:
      Hammox.stub(SettingsMock, :quotas, fn ->
        Map.merge(SettingsImpl.quotas(), Map.new(over))
      end)

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)
end
