defmodule Ehos.Environments.AtCountTest do
  # D-156: a refusal at a count of ephemeral environments names what holds it, as the caller may
  # read it: each environment, its expiry, and the build its newest deployment in force runs.
  #
  # Not async: templates share a unique default (see Ehos.Environments.TemplatesTest).
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Builds.Build
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Deployments.Deployment
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments.{ClusterMock, Environment, SettingsImpl, SettingsMock, Templates}

  @moduletag evidence: "D-156"

  @digest "sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    {:ok, _} = Templates.create(admin, %{"name" => "standard", "default" => true})

    version = submit_manifest!(administrator)
    office = Repo.get!(Application, version.application_id)
    other = Repo.insert!(%Application{name: "other"})

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, office.id})
    stranger = person_fixture()
    bind_role(stranger, "ehos.application_administrator", {:application, other.id})

    %{
      admin: admin,
      deployer: Scope.for_person(deployer),
      stranger: Scope.for_person(stranger),
      office: office,
      other: other,
      version: version
    }
  end

  test "at the application's count, names its environments with their builds and expiries", c do
    mock_ephemeral(per_application: 3, per_installation: 6)
    one = ephemeral!(c.deployer, c.office, "office-pr-1")
    two = ephemeral!(c.deployer, c.office, "office-pr-2")
    three = ephemeral!(c.deployer, c.office, "office-main")
    older = build!(c, %{"pull_request" => %{"number" => 11, "title" => "Older"}})
    newer = build!(c, %{"pull_request" => %{"number" => 12, "title" => "Rooms by floor"}})

    # The newest deployment that may be in force names the build; a withdrawn one names none.
    deployment!(c, one, older, :superseded)
    deployment!(c, one, newer, :active)
    deployment!(c, three, nil, :active)
    deployment!(c, two, older, :withdrawn)

    assert {:error, {:too_many_for_application, %{cap: 3, environments: held, more: 0}}} =
             EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "office-pr-13",
               "application" => c.office.name
             })

    assert for(%{environment: e, build: b} <- held, do: {e.name, e.expires_at, b && b.id}) == [
             {"office-main", three.expires_at, nil},
             {"office-pr-1", one.expires_at, newer.id},
             {"office-pr-2", two.expires_at, nil}
           ]

    assert %{environment: %{application: %Application{name: "office"}}, build: %Build{} = build} =
             Enum.at(held, 1)

    assert build.stated["pull_request"] == %{"number" => 12, "title" => "Rooms by floor"}

    # The record keeps the cap, the ids listed and what the caller gave, never a name, ref or title.
    assert %Event{reason: "too_many_for_application", details: details} =
             Repo.one!(from e in Event, where: e.outcome == :refused)

    assert details == %{
             "cap" => 3,
             "listed" => [three.id, one.id, two.id],
             "more" => 0,
             "name" => "office-pr-13",
             "type" => "ephemeral",
             "application" => "office",
             # What the caller left out, as the record keeps it.
             "template" => "nil",
             "expires_in" => "nil"
           }
  end

  test "names at most 20, and says how many more", c do
    mock_ephemeral(per_application: 21, per_installation: 21)

    for n <- 1..21,
        do: ephemeral!(c.deployer, c.office, "office-#{String.pad_leading("#{n}", 2, "0")}")

    assert {:error, {:too_many_for_application, %{environments: held, more: 1}}} =
             EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "office-22",
               "application" => c.office.name
             })

    assert length(held) == 20
    assert List.last(held).environment.name == "office-20"
  end

  test "at the installation's count, names every environment, but only builds the caller reads",
       c do
    mock_ephemeral(per_application: 3, per_installation: 3)
    office = ephemeral!(c.deployer, c.office, "office-pr-1")
    deployment!(c, office, build!(c, %{}), :active)
    ephemeral!(c.stranger, c.other, "other-pr-1")
    # D-133: an environment of no application holds office's build, read as office's.
    {:ok, uat} =
      EnvironmentLifecycle.create(Scope.release(), %{name: "uat", type: "ephemeral"})

    deployment!(c, uat, build!(c, %{"title" => "Rooms by floor"}), :active)

    # The stranger deploys only other, so reads every environment (D-82) but not office's builds.
    assert {:error, {:too_many_ephemeral, %{cap: 3, environments: held}}} =
             EnvironmentLifecycle.create_ephemeral(c.stranger, %{
               "name" => "other-pr-2",
               "application" => c.other.name
             })

    assert for(%{environment: e, build: b} <- held, do: {e.name, b}) == [
             {"office-pr-1", nil},
             {"other-pr-1", nil},
             {"uat", nil}
           ]

    assert {:error, {:too_many_ephemeral, %{environments: held}}} =
             EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "office-pr-2",
               "application" => c.office.name
             })

    assert [%Build{}, nil, %Build{stated: %{"title" => "Rooms by floor"}}] =
             Enum.map(held, & &1.build)
  end

  @tag evidence: "D-121"
  test "to a pipeline, names nothing but the cap and, for a pull request, its own preview", c do
    mock_ephemeral(per_application: 2, per_installation: 6)
    ephemeral!(c.deployer, c.office, "office-pr-1")
    two = ephemeral!(c.deployer, c.office, "office-pr-2")
    stated = %{"pull_request" => %{"number" => 2, "title" => "Rooms"}}
    deployment!(c, two, build!(c, stated), :active)
    identity = identity!(c)
    pipeline = Scope.deployment_identity(identity, c.deployer.person)
    pinned = Scope.deployment_identity(%{identity | reaches: "office-pr-2"}, c.deployer.person)

    assert {:error, {:too_many_for_application, %{cap: 2, environments: [], more: 0}}} =
             EnvironmentLifecycle.create_ephemeral(pipeline, %{
               "name" => "office-pr-3",
               "application" => c.office.name
             })

    # Its own preview, by name and expiry alone: the build stays with the people who read builds.
    assert {:error, {:too_many_for_application, %{environments: [held], more: 0}}} =
             EnvironmentLifecycle.create_ephemeral(pinned, %{
               "name" => "office-pr-2",
               "application" => c.office.name
             })

    assert %{environment: %{name: "office-pr-2"}, build: nil} = held

    # At the installation's count the same.
    mock_ephemeral(per_application: 6, per_installation: 3)
    ephemeral!(c.stranger, c.other, "other-pr-1")

    assert {:error, {:too_many_ephemeral, %{cap: 3, environments: [], more: 0}}} =
             EnvironmentLifecycle.create_ephemeral(pipeline, %{
               "name" => "office-pr-3",
               "application" => c.office.name
             })

    assert {:error, {:too_many_ephemeral, %{environments: [%{environment: own}]}}} =
             EnvironmentLifecycle.create_ephemeral(pinned, %{
               "name" => "office-pr-2",
               "application" => c.office.name
             })

    assert own.name == "office-pr-2"
  end

  @tag evidence: "D-121"
  test "a pipeline's refusal is recorded with the ids it was shown, never a name EHOS read", c do
    mock_ephemeral(per_application: 2, per_installation: 6)
    ephemeral!(c.deployer, c.office, "office-pr-1")
    two = ephemeral!(c.deployer, c.office, "office-pr-2")

    deployment!(
      c,
      two,
      build!(c, %{"pull_request" => %{"number" => 2, "title" => "Rooms"}}),
      :active
    )

    identity = identity!(c)
    pipeline = Scope.deployment_identity(identity, c.deployer.person)
    pinned = Scope.deployment_identity(%{identity | reaches: "office-pr-2"}, c.deployer.person)

    {:error, {:too_many_for_application, _}} =
      EnvironmentLifecycle.create_ephemeral(pipeline, %{
        "name" => "office-pr-3",
        "application" => c.office.name
      })

    {:error, {:too_many_for_application, _}} =
      EnvironmentLifecycle.create_ephemeral(pinned, %{
        "name" => "office-pr-2",
        "application" => c.office.name
      })

    recorded =
      Repo.all(
        from e in Event,
          where: e.outcome == :refused,
          # By the name asked for, not by time, which two records may share.
          order_by: [desc: fragment("?->>'name'", e.details)],
          select: {e.reason, e.details}
      )

    # The name in each is the one the run asked for, and the person it acts for; the list is ids,
    # as far as the run reaches.
    assert recorded == [
             {"too_many_for_application",
              %{
                "cap" => 2,
                "listed" => [],
                "more" => 0,
                "name" => "office-pr-3",
                "on_behalf_of" => c.deployer.person.id,
                "type" => "ephemeral",
                "application" => "office",
                "template" => "nil",
                "expires_in" => "nil"
              }},
             {"too_many_for_application",
              %{
                "cap" => 2,
                "listed" => [two.id],
                "more" => 0,
                "name" => "office-pr-2",
                "on_behalf_of" => c.deployer.person.id,
                "type" => "ephemeral",
                "application" => "office",
                "template" => "nil",
                "expires_in" => "nil"
              }}
           ]
  end

  defp ephemeral!(scope, application, name) do
    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(scope, %{
        "name" => name,
        "application" => application.name
      })

    environment
  end

  defp identity!(c) do
    {:ok, trust} =
      DeploymentIdentities.trust(c.admin, c.office.name, %{
        "repository" => "EmpoweredHouse/office",
        "repository_owner_id" => 101,
        "repository_id" => System.unique_integer([:positive]),
        "refs" => ["refs/pull/*/merge"]
      })

    %{Repo.get!(DeploymentIdentity, trust.id) | on_behalf_of: c.deployer.person}
  end

  defp build!(c, stated) do
    Repo.insert!(%Build{
      application_id: c.office.id,
      image: "ghcr.io/empoweredhouse/office@" <> @digest,
      image_digest: @digest,
      manifest: "{}",
      manifest_digest: c.version.digest,
      bundle_digest: String.duplicate("e", 64),
      graph_skipped_versions: [],
      repository: "EmpoweredHouse/office",
      repository_id: 1,
      ref: "refs/pull/12/merge",
      commit: String.duplicate("c", 40),
      run_id: System.unique_integer([:positive]),
      run_attempt: 1,
      stated: stated,
      registered_by_id: c.admin.person.id,
      registered_at: DateTime.utc_now()
    })
  end

  defp deployment!(c, %Environment{} = environment, build, state) do
    Repo.insert!(%Deployment{
      application_id: c.office.id,
      environment_id: environment.id,
      manifest_version_id: c.version.id,
      build_id: build && build.id,
      image: "ghcr.io/empoweredhouse/office@" <> @digest,
      image_digest: @digest,
      manifest_digest: c.version.digest,
      authority_digest: @digest,
      names: [],
      object: "office-#{environment.name}",
      state: state,
      deployed_by_id: c.admin.person.id
    })
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)

  defp mock_environment_status_not_found,
    do: stub(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)

  defp mock_apply_environment_ok,
    do: stub(ClusterMock, :apply_environment, fn _environment -> :ok end)
end
