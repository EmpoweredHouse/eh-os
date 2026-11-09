defmodule Ehos.DeploymentIdentities.GitHubAccountsTest do
  # D-110 (#530): a GitHub account linked to a person by two people. The person claims it from a
  # run of theirs EHOS refused, whose id and login GitHub signed, and a people manager who is not
  # them confirms it, or they themselves when nobody else may (D-152); then that account's runs
  # deploy on the person's behalf.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts}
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
    assert exchange(c) == @refused

    assert [%{github_id: github_id, login: "grace-gh", exchange: exchange}] =
             GitHubAccounts.claimable(c.grace)

    assert github_id == c.actor_id

    assert {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)
    assert is_nil(claim.confirmed_at)
    # A claim alone links nothing.
    assert exchange(c) == @refused
    assert GitHubAccounts.claimable(c.grace) == []

    assert {:ok, [waiting]} = GitHubAccounts.waiting(c.admin)
    assert waiting.account.id == claim.id
    refute waiting.contested
    # What a people manager judges by: the run GitHub signed, not a login its owner chose.
    assert waiting.run.repository == "EmpoweredHouse/ledger"
    assert waiting.run.ref == "refs/pull/7/merge"
    assert waiting.run.event_name == "pull_request"
    assert waiting.run.run_url == "https://github.com/EmpoweredHouse/ledger/actions/runs/40001"

    assert {:ok, linked} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
    assert linked.confirmed_by_id == c.admin.person.id
    assert {:ok, %{"access_token" => _}} = exchange(c)

    assert [%Event{outcome: :allowed, subject_id: subject}] = rows("github_account.claim")
    assert subject == c.grace.person.id
    assert [%Event{outcome: :allowed, actor_id: actor}] = rows("github_account.confirm")
    assert actor == c.admin.person.id
  end

  test "nobody confirms their own claim while another people manager could", c do
    {:error, 400, _, _} = exchange(c)
    bind_role(c.grace.person, "ehos.administrator")
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)

    assert {:ok, [%{confirmable: false}]} = GitHubAccounts.waiting(c.grace)
    assert GitHubAccounts.confirmable(c.grace) == {:ok, 0}
    assert GitHubAccounts.confirm(c.grace, claim.id, github_id) == {:error, :self}
    assert is_nil(Repo.get!(GitHubAccount, claim.id).confirmed_at)
  end

  # D-152 (#1092): an installation of one person links its own account.
  @tag evidence: "D-152"
  test "the only people manager confirms their own claim, recorded as a self-confirmation", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.admin)
    {:ok, claim} = GitHubAccounts.claim(c.admin, exchange)

    assert {:ok, [%{confirmable: true}]} = GitHubAccounts.waiting(c.admin)
    assert GitHubAccounts.confirmable(c.admin) == {:ok, 1}
    assert {:ok, linked} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
    assert linked.confirmed_by_id == c.admin.person.id
    assert {:ok, %{"access_token" => _}} = exchange(c)

    assert [%Event{outcome: :allowed, details: %{"self_confirmed" => true}}] =
             rows("github_account.confirm")
  end

  @tag evidence: "D-152"
  test "a disabled people manager could not confirm, so the other confirms their own", c do
    {:error, 400, _, _} = exchange(c)
    bind_role(c.grace.person, "ehos.administrator")
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.admin)
    {:ok, claim} = GitHubAccounts.claim(c.admin, exchange)
    assert GitHubAccounts.confirm(c.admin, claim.id, github_id) == {:error, :self}

    {:ok, _disabled} = Accounts.disable_person(c.admin, c.grace.person)

    assert {:ok, _linked} = GitHubAccounts.confirm(c.admin, claim.id, github_id)
  end

  @tag evidence: "D-152"
  test "a confirmation by another people manager is recorded as not a self-confirmation", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)
    {:ok, _linked} = GitHubAccounts.confirm(c.admin, claim.id, github_id)

    assert [%Event{details: %{"self_confirmed" => false}}] = rows("github_account.confirm")
  end

  test "only a people manager confirms, and only the claim shown", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)

    other = Scope.for_person(person_fixture())
    assert GitHubAccounts.confirm(other, claim.id, github_id) == {:error, :forbidden}
    assert GitHubAccounts.waiting(other) == {:error, :forbidden}
    assert GitHubAccounts.confirm(c.admin, claim.id, github_id + 1) == {:error, :changed}

    {:ok, _} = GitHubAccounts.remove(c.grace, claim.id)
    assert GitHubAccounts.confirm(c.admin, claim.id, github_id) == {:error, :changed}

    assert GitHubAccounts.confirm(c.admin, Ecto.UUID.generate(), github_id) ==
             {:error, :not_found}
  end

  test "a person claims only a run in an application they may deploy, never one typed", c do
    {:error, 400, _, _} = exchange(c)
    stranger = Scope.for_person(person_fixture())

    assert GitHubAccounts.claimable(stranger) == []
    [%{exchange: exchange}] = GitHubAccounts.claimable(c.grace)
    assert GitHubAccounts.claim(stranger, exchange) == {:error, :not_claimable}
    assert GitHubAccounts.claim(c.grace, Ecto.UUID.generate()) == {:error, :not_claimable}
    assert GitHubAccounts.claim(c.grace, "not-an-id") == {:error, :not_claimable}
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
    assert GitHubAccounts.confirm(c.admin, malloris.id, github_id) == {:error, :already_linked}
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

    assert GitHubAccounts.remove(Scope.for_person(person_fixture()), claim.id) ==
             {:error, :forbidden}

    assert {:ok, removed} = GitHubAccounts.remove(c.grace, claim.id)
    assert removed.removed_at
    assert exchange(c) == @refused
    assert GitHubAccounts.remove(c.grace, claim.id) == {:error, :not_found}
  end

  test "a bot's account is never offered or claimed", c do
    {:error, 400, _, _} = exchange(c)

    claims =
      claims(%{
        "repository_id" => to_string(c.repository_id),
        "actor_id" => "49699333",
        "actor" => "dependabot[bot]"
      })

    {:error, 400, _, _} =
      SignIn.token(%{
        "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id" => "github-actions",
        "subject_token" => token(claims),
        "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
        "audience" => "ehos"
      })

    assert [%{login: "grace-gh"}] = GitHubAccounts.claimable(c.grace)

    [bot_run] =
      Repo.all(
        from e in Event,
          where:
            e.action == "deployment_identity.exchange" and
              fragment("?->>'actor'", e.details) == "dependabot[bot]"
      )

    assert GitHubAccounts.claim(c.grace, bot_run.id) == {:error, :not_claimable}
  end

  test "a person claims an account once, and a second claimant is flagged to the confirmer", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange}] = GitHubAccounts.claimable(c.grace)

    assert {:ok, _} = GitHubAccounts.claim(c.grace, String.upcase(exchange))
    assert GitHubAccounts.claim(c.grace, exchange) == {:error, :not_claimable}

    mallory = person_fixture()
    bind_role(mallory, "ehos.platform_operator", {:application, c.application.id})
    {:ok, _} = GitHubAccounts.claim(Scope.for_person(mallory), exchange)

    assert {:ok, waiting} = GitHubAccounts.waiting(c.admin)
    assert length(waiting) == 2
    assert Enum.all?(waiting, & &1.contested)
  end

  test "a GitHub id that is not one is the claim changed, never a crash", c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)

    for forged <- [%{}, [-1], "12a", nil, -1, 1.5, "99999999999999999999"] do
      assert GitHubAccounts.confirm(c.admin, claim.id, forged) == {:error, :changed}
    end
  end

  test "a people manager's removal of someone else's account is recorded with the capability",
       c do
    {:error, 400, _, _} = exchange(c)
    [%{exchange: exchange, github_id: github_id}] = GitHubAccounts.claimable(c.grace)
    {:ok, claim} = GitHubAccounts.claim(c.grace, exchange)
    {:ok, _} = GitHubAccounts.confirm(c.admin, claim.id, github_id)

    assert {:ok, _} = GitHubAccounts.remove(c.admin, claim.id)

    assert [%Event{outcome: :allowed, capability: "ehos.people.manage"}] =
             rows("github_account.remove")
  end
end
