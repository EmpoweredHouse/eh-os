defmodule Ehos.Deployments.SourceTest do
  # D-129 (#789): a pipeline's deployment is named by the exchange that issued its credential, and
  # only an exchange of the identity that deploys: a `jti` another identity's exchange names gives
  # no source, as a forged or colliding one would.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities
  alias Ehos.Deployments.Source

  @moduletag evidence: "D-129"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    name = "source#{System.unique_integer([:positive])}"
    submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    [exchanged, deploying] =
      for repository <- ["EmpoweredHouse/ledger", "EmpoweredHouse/journal"] do
        {:ok, identity} =
          DeploymentIdentities.trust(admin, name, %{
            "repository" => repository,
            "repository_owner_id" => 101,
            "repository_id" => System.unique_integer([:positive]),
            "refs" => ["refs/heads/main"]
          })

        identity
      end

    %{exchanged: exchanged, deploying: deploying, jti: Ecto.UUID.generate()}
  end

  # The record Ehos.DeploymentIdentities.Exchange makes of an exchange, allowed unless said.
  defp exchange!(identity, jti, outcome \\ :allowed) do
    Repo.insert!(%Event{
      via: :api,
      action: "deployment_identity.exchange",
      outcome: outcome,
      reason: if(outcome == :refused, do: "repository_not_trusted"),
      subject_id: identity.id,
      details: %{
        "credential_jti" => jti,
        "repository" => "EmpoweredHouse/ledger",
        "ref" => "refs/heads/main",
        "sha" => String.duplicate("a", 40),
        "event_name" => "push",
        "run_id" => 40_001,
        "run_attempt" => 1
      }
    })
  end

  defp source(identity, jti),
    do: Source.of(Scope.deployment_identity(identity, nil), credential_jti: jti)

  test "the identity whose exchange issued the credential is named by its run", c do
    exchange!(c.exchanged, c.jti)

    assert %{"kind" => "github_run", "run_id" => 40_001} = source(c.exchanged, c.jti)
  end

  test "another identity's exchange naming the same jti gives no source", c do
    exchange!(c.exchanged, c.jti)

    assert source(c.deploying, c.jti) == nil
  end

  test "a refused exchange naming the jti gives no source", c do
    exchange!(c.exchanged, c.jti, :refused)

    assert source(c.exchanged, c.jti) == nil
  end
end
