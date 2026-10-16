defmodule Ehos.DeploymentIdentities.GitHubAccountsTest do
  # D-110 (#530): a GitHub account linked to a person by two people. The person claims it from a
  # run of theirs EHOS refused, whose id and login GitHub signed, and a people manager who is not
  # them confirms it; then that account's runs deploy on the person's behalf.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    application = Repo.get!(Application, submit_manifest!(administrator).application_id)
    repository_id = System.unique_integer([:positive])
    actor_id = System.unique_integer([:positive])

    {:ok, trust} =
      DeploymentIdentities.trust(admin, application.name, %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => repository_id,
        "refs" => ["refs/pull/*/merge"]
      })

    grace = person_fixture()
    bind_role(grace, "ehos.platform_operator", {:application, application.id})

    %{
      admin: admin,
      application: application,
      trust: trust,
      grace: Scope.for_person(grace),
      repository_id: repository_id,
      actor_id: actor_id
    }
  end

  defp exchange(c, actor_id \\ nil) do
    claims =
      claims(%{
        "repository_id" => to_string(c.repository_id),
        "actor_id" => to_string(actor_id || c.actor_id),
        "actor" => "grace-gh"
      })

    SignIn.token(%{
      "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
      "client_id" => "github-actions",
      "subject_token" => token(claims),
      "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
      "audience" => "ehos"
    })
  end

  defp rows(action), do: Repo.all(from e in Event, where: e.action == ^action)

  test "a person claims their account from a refused run, a people manager confirms it, and the run's next token deploys",
       c do
    assert {:error, 400, "invalid_grant", _} = exchange(c)

    assert [%{github_id: github_id, login: "grace-gh", exchange: exchange}] =
             GitHubAccounts.claimable(c.grace)

    assert github_id == c.actor_id

    assert {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)
    assert is_nil(claim.confirmed_at)
    # A claim alone links nothing.
    assert {:error, 400, "invalid_grant", _} = exchange(c)
    assert GitHubAccounts.claimable(c.grace) == []

    assert {:ok, [waiting]} = GitHubAccounts.waiting(c.admin)
    assert waiting.id == claim.id

    assert {:ok, linked} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
    assert linked.confirmed_by_id == c.admin.person.id
    assert {:ok, %{"access_token" => _}} = exchange(c)

    assert [%Event{outcome: :allowed, subject_id: subject}] = rows("github_account.claim")
    assert subject == c.grace.person.id
    assert [%Event{outcome: :allowed, actor_id: actor}] = rows("github_account.confirm")
    assert actor == c.admin.person.id
  end

  test "nobody confirms their own claim", c do
    {:error, 400, _, _} = exchange(c)
    bind_role(c.grace.person, "ehos.administrator")
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)

    assert {:error, :self} = GitHubAccounts.confirm(c.grace, claim.id, github_id)
    assert is_nil(Repo.get!(GitHubAccount, claim.id).confirmed_at)
  end

  test "only a people manager confirms, and only the claim shown", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)

    other = Scope.for_person(person_fixture())
    assert {:error, :forbidden} = GitHubAccounts.confirm(other, claim.id, github_id)
    assert {:error, :forbidden} = GitHubAccounts.waiting(other)
    assert {:error, :changed} = GitHubAccounts.confirm(c.admin, claim.id, github_id + 1)

    {:ok, _} = GitHubAccounts.remove(c.grace, claim.id)
    assert {:error, :changed} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
    assert {:error, :not_found} = GitHubAccounts.confirm(c.admin, Ecto.UUID.generate(), github_id)
  end

  test "a person claims only a run in an application they may deploy, never one typed", c do
    {:error, 400, _, _} = exchange(c)
    stranger = Scope.for_person(person_fixture())

    assert GitHubAccounts.claimable(stranger) == []
    [%{exchange: exchange}] = GitHubAccounts.claimable(c.grace)
    assert {:error, :not_claimable} = GitHubAccounts.claim(stranger, exchange)
    assert {:error, :not_claimable} = GitHubAccounts.claim(c.grace, Ecto.UUID.generate())
    assert {:error, :not_claimable} = GitHubAccounts.claim(c.grace, "not-an-id")
    assert [%Event{outcome: :refused} | _] = rows("github_account.claim")
  end

  test "an account another person has linked is not theirs to take", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)

    mallory = person_fixture()
    bind_role(mallory, "ehos.platform_operator", {:application, c.application.id})
    mallory = Scope.for_person(mallory)

    {:ok, graces} = GitHubAccounts.claim(c.grace, exchange)
    {:ok, malloris} = GitHubAccounts.claim(mallory, exchange)

    assert {:ok, _} = GitHubAccounts.confirm(c.admin, graces.id, github_id)
    assert {:error, :already_linked} = GitHubAccounts.confirm(c.admin, malloris.id, github_id)
    # And it is no longer offered to anyone.
    assert GitHubAccounts.claimable(mallory) == []
  end

  test "a removed account no longer deploys, and only its person or a people manager removes it",
       c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)
    {:ok, _} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
    assert {:ok, _} = exchange(c)

    assert {:error, :forbidden} =
             GitHubAccounts.remove(Scope.for_person(person_fixture()), claim.id)

    assert {:ok, removed} = GitHubAccounts.remove(c.grace, claim.id)
    assert removed.removed_at
    assert {:error, 400, "invalid_grant", _} = exchange(c)
    assert {:error, :not_found} = GitHubAccounts.remove(c.grace, claim.id)
  end
end
