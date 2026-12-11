defmodule Ehos.DeploymentIdentities.GitHubAccountsTest do
  # D-110 (#530): a GitHub account linked to a person deploys on their behalf, until the person or
  # a people manager removes it. D-222 ended D-110's claims and their confirmation: a person links
  # their account by signing in with GitHub, and the attempts to link are pruned once past their
  # time.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts, GitHubLinkAttempt}
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  # Every refusal of an exchange says the same, so a token learns nothing of why.
  @refused {:error, 400, "invalid_grant", "the token was not accepted"}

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

  defp exchange(c) do
    claims =
      claims(%{
        "repository_id" => to_string(c.repository_id),
        "actor_id" => to_string(c.actor_id),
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

  test "a link proved by a claim deploys on its person's behalf", c do
    assert exchange(c) == @refused
    link!(c.grace, c.actor_id)

    assert {:ok, %{"access_token" => _}} = exchange(c)
    assert [%GitHubAccount{login: "grace-gh", proof: :run_claim}] = GitHubAccounts.mine(c.grace)
  end

  @tag evidence: "D-222"
  test "a claim and a confirmation are refused, unrecorded, and no claim waits", c do
    assert exchange(c) == @refused
    other = Scope.for_person(person_fixture())

    assert GitHubAccounts.claimable(c.grace) == []
    assert GitHubAccounts.claim(c.grace, Ecto.UUID.generate()) == {:error, :forbidden}

    assert GitHubAccounts.confirm(c.admin, Ecto.UUID.generate(), c.actor_id) ==
             {:error, :forbidden}

    assert GitHubAccounts.waiting(c.admin) == {:ok, []}
    assert GitHubAccounts.confirmable(c.admin) == {:ok, 0}
    assert GitHubAccounts.waiting(other) == {:error, :forbidden}
    assert GitHubAccounts.confirmable(other) == {:error, :forbidden}

    assert Repo.all(GitHubAccount) == []
    assert rows("github_account.claim") == []
    assert rows("github_account.confirm") == []
  end

  test "a removed account no longer deploys, and only its person or a people manager removes it",
       c do
    link = link!(c.grace, c.actor_id)
    assert {:ok, _} = exchange(c)

    assert GitHubAccounts.remove(Scope.for_person(person_fixture()), link.id) ==
             {:error, :forbidden}

    assert {:ok, removed} = GitHubAccounts.remove(c.grace, link.id)
    assert removed.removed_at
    assert exchange(c) == @refused
    assert GitHubAccounts.remove(c.grace, link.id) == {:error, :not_found}
    assert GitHubAccounts.mine(c.grace) == []
  end

  test "a people manager's removal of someone else's account is recorded with the capability",
       c do
    link = link!(c.grace, c.actor_id)

    assert {:ok, _} = GitHubAccounts.remove(c.admin, link.id)

    assert [%Event{outcome: :allowed, capability: "ehos.people.manage"}] =
             rows("github_account.remove")
  end

  describe "prune_link_attempts/0" do
    @describetag evidence: "D-222"

    test "forgets the attempts expired over an hour ago, and keeps an unseen notice of a grant left on GitHub",
         c do
      now = DateTime.utc_now(:second)
      long_ago = DateTime.add(now, -2, :hour)
      person = c.grace.person

      expired = attempt!(person, expires_at: long_ago)
      seen = attempt!(person, expires_at: long_ago, revoke_failed: true, notice_seen_at: now)
      unseen = attempt!(person, expires_at: long_ago, revoke_failed: true, outcome: :linked)
      lately = attempt!(person, expires_at: DateTime.add(now, -30, :minute), outcome: :denied)
      live = attempt!(person, expires_at: DateTime.add(now, 10, :minute), outcome: nil)

      assert GitHubAccounts.prune_link_attempts() == :ok

      assert Repo.all(from a in GitHubLinkAttempt, select: a.id, order_by: a.expires_at) ==
               [unseen.id, lately.id, live.id]

      refute Repo.get(GitHubLinkAttempt, expired.id)
      refute Repo.get(GitHubLinkAttempt, seen.id)
    end
  end

  # A link as D-110 made it, which the migration to D-222 kept as proved by a claim.
  defp link!(scope, github_id) do
    Repo.insert!(%GitHubAccount{
      person_id: scope.person.id,
      github_id: github_id,
      login: "grace-gh",
      linked_at: DateTime.utc_now(:second),
      proof: :run_claim
    })
  end

  # An attempt to link, ended unless `outcome: nil` says it still waits; one person holds one live.
  defp attempt!(person, fields) do
    Repo.insert!(
      struct!(
        %GitHubLinkAttempt{
          person_id: person.id,
          state_hash: :crypto.strong_rand_bytes(32),
          started_by: :console,
          outcome: :not_yours
        },
        fields
      )
    )
  end
end
