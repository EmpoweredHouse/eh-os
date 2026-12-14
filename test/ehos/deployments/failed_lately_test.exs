defmodule Ehos.Deployments.FailedLatelyTest do
  # #2365: the deployments that failed in a person's applications, which Home shows until a later
  # deployment succeeds there, for 7 days at most.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, version.application_id})

    %{
      administrator: administrator,
      version: version,
      application_id: version.application_id,
      staging: staging,
      scope: Scope.for_person(reader)
    }
  end

  test "lists the latest deployment of an environment when it failed", c do
    failed = deployment(c, :failed)

    assert ids(Deployments.failed_lately(c.scope, [c.application_id])) == [failed.id]

    [listed] = Deployments.failed_lately(c.scope, [c.application_id])
    assert {listed.application.name, listed.environment.name} == {"office", c.staging.name}
  end

  test "lists a failure while a later deployment is still on its way", c do
    failed = deployment(c, :failed)
    deployment(c, :activating)

    assert ids(Deployments.failed_lately(c.scope, [c.application_id])) == [failed.id]
  end

  test "lists only the latest of several failures in one environment", c do
    deployment(c, :failed)
    latest = deployment(c, :failed)

    assert ids(Deployments.failed_lately(c.scope, [c.application_id])) == [latest.id]
  end

  test "lists a failure when a later deployment was superseded before it was written", c do
    failed = deployment(c, :failed)
    deployment(c, :superseded)
    deployment(c, :activating)

    assert ids(Deployments.failed_lately(c.scope, [c.application_id])) == [failed.id]
  end

  test "drops a failure once a later deployment succeeds in the environment", c do
    deployment(c, :failed)
    deployment(c, :active)

    assert Deployments.failed_lately(c.scope, [c.application_id]) == []
  end

  test "drops a failure once a later deployment is withdrawn from the environment", c do
    deployment(c, :failed)
    deployment(c, :withdrawn)

    assert Deployments.failed_lately(c.scope, [c.application_id]) == []
  end

  test "drops a failure older than 7 days", c do
    deployment(c, :failed, updated_at: DateTime.add(DateTime.utc_now(), -8, :day))

    assert Deployments.failed_lately(c.scope, [c.application_id]) == []
  end

  test "drops a failure in a removed environment", c do
    deployment(c, :failed)
    c.staging |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second)) |> Repo.update!()

    assert Deployments.failed_lately(c.scope, [c.application_id]) == []
  end

  test "lists nothing of the applications not asked for", c do
    deployment(c, :failed)

    assert Deployments.failed_lately(c.scope, []) == []
    assert Deployments.failed_lately(c.scope, [Ecto.UUID.generate()]) == []
  end

  test "lists nothing to a person who may not read the deployments there", c do
    deployment(c, :failed)
    log_reader = person_fixture()
    bind_role(log_reader, "ehos.log_reader", {:application, c.application_id})

    assert Deployments.failed_lately(Scope.for_person(log_reader), [c.application_id]) == []
    assert Deployments.failed_lately(nil, [c.application_id]) == []
  end

  test "lists nothing of a copy of the application in another application's preview", c do
    preview =
      Repo.insert!(%Ehos.Environments.Environment{
        name: "other-pr-#{System.unique_integer([:positive])}",
        type: :ephemeral,
        expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day),
        template_id: Repo.insert!(%Ehos.Environments.Template{name: unique_name()}).id,
        application_id: Repo.insert!(%Ehos.Applications.Application{name: unique_name()}).id
      })

    deployment(%{c | staging: preview}, :failed)

    assert Deployments.failed_lately(c.scope, [c.application_id]) == []
  end

  defp unique_name, do: "other#{System.unique_integer([:positive])}"

  defp ids(deployments), do: Enum.map(deployments, & &1.id)

  defp deployment(c, state, attrs \\ []) do
    Repo.insert!(
      struct!(
        %Deployment{
          application_id: c.application_id,
          environment_id: c.staging.id,
          manifest_version_id: c.version.id,
          image: "registry.example/office@sha256:" <> String.duplicate("ab", 32),
          image_digest: "sha256:" <> String.duplicate("ab", 32),
          manifest_digest: "sha256:" <> String.duplicate("0", 64),
          authority_digest: "sha256:" <> String.duplicate("0", 64),
          names: [],
          object: "office-#{c.staging.name}",
          state: state,
          deployed_by_id: c.administrator.id
        },
        attrs
      )
    )
  end
end
