defmodule Ehos.DeploymentIdentities.ExchangeTest do
  # D-110 (#530): a GitHub Actions token exchanged at the token endpoint for a deployment
  # identity's credential, in the record's order, each exchange whose repository is trusted
  # recorded with what the token said.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.GitHubAccountsFixtures

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  # Every refusal of an exchange says the same, so a token learns nothing of why; but a token that
  # passed every check save its actor is told how to link it (D-222).
  @refused {:error, 400, "invalid_grant", "the token was not accepted"}
  @unlinked {:error, 400, "invalid_grant",
             "the GitHub account that started this run is linked to no person in EHOS, and this " <>
               "installation has no GitHub App to link it. Ask the installation administrator " <>
               "to run ehosctl upgrade --github-app"}

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    application = Repo.get!(Application, submit_manifest!(administrator).application_id)

    # Each test its own repository, so no test spends another's allowance.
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
    link(grace, actor_id)

    %{
      admin: admin,
      administrator: administrator,
      application: application,
      trust: trust,
      grace: grace,
      repository_id: repository_id,
      actor_id: actor_id
    }
  end

  defp link(person, github_id) do
    now = DateTime.utc_now(:second)

    github_account_fixture(person,
      github_id: github_id,
      login: "grace",
      linked_at: now,
      proof: :run_claim
    )
  end

  defp claims_for(c, changes \\ %{}) do
    claims(
      Map.merge(
        %{
          "repository_id" => to_string(c.repository_id),
          "actor_id" => to_string(c.actor_id)
        },
        changes
      )
    )
  end

  defp exchange(token, changes \\ %{}) do
    SignIn.token(
      Map.merge(
        %{
          "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
          "client_id" => "github-actions",
          "subject_token" => token,
          "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
          "audience" => "ehos"
        },
        changes
      )
    )
  end

  defp rows(c) do
    Repo.all(
      from e in Event,
        where: e.action == "deployment_identity.exchange" and e.subject_id == ^c.trust.id
    )
  end

  defp refused_as(c, reason) do
    answer = if reason.reason == "actor_unknown", do: @unlinked, else: @refused
    assert exchange(token(claims_for(c, reason.claims))) == answer
    assert [row] = rows(c)
    assert row.outcome == :refused
    assert row.reason == reason.reason
    assert row.application_id == c.application.id
    row
  end

  describe "an exchange accepted" do
    test "gives the identity a ten-minute credential for EHOS's API, acting for the person", c do
      assert {:ok, response} = exchange(token(claims_for(c)))

      assert %{
               "access_token" => credential,
               "issued_token_type" => "urn:ietf:params:oauth:token-type:access_token",
               "token_type" => "Bearer",
               "expires_in" => 600
             } = response

      refute Map.has_key?(response, "refresh_token")

      assert {:ok, claims} = Credentials.verify(credential, "ehos")
      assert claims["sub"] == c.trust.id
      assert claims["ehos_on_behalf_of"] == c.grace.id
      assert claims["client_id"] == "github-actions"
      assert claims["cap"] == []

      assert [row] = rows(c)
      assert row.outcome == :allowed
      assert row.actor_id == c.trust.id
      assert row.via == :api
      assert row.details["person"] == c.grace.id
      assert row.details["credential_jti"] == claims["jti"]
      assert row.details["ref"] == "refs/pull/7/merge"
      assert row.details["actor_id"] == c.actor_id
      assert row.details["run_id"] == 40_001
    end

    # D-121, #597: a pull request's run reaches only its own preview.
    test "for a pull request's run, names the one environment it reaches", c do
      {:ok, %{"access_token" => credential}} = exchange(token(claims_for(c)))

      assert {:ok, %{"ehos_environment" => reaches}} = Credentials.verify(credential, "ehos")
      assert reaches == "#{c.application.name}-pr-7"
      assert [%Event{details: %{"reaches" => ^reaches}}] = rows(c)
    end

    test "for a pull request's ref that names no number, reaches no environment at all", c do
      Repo.update_all(
        from(d in Ehos.DeploymentIdentities.DeploymentIdentity, where: d.id == ^c.trust.id),
        set: [refs: ["refs/pull/*/merge", "refs/pull/*/head"]]
      )

      for ref <- ["refs/pull/7/head", "refs/pull/0/merge", "refs/pull/07/merge"] do
        token = token(claims_for(c, %{"ref" => ref, "jti" => Ecto.UUID.generate()}))
        {:ok, %{"access_token" => credential}} = exchange(token)

        assert {:ok, %{"ehos_environment" => ""}} = Credentials.verify(credential, "ehos"), ref
      end
    end

    test "for a run of a branch, names none, so it reaches the application's previews", c do
      Repo.update_all(
        from(d in Ehos.DeploymentIdentities.DeploymentIdentity, where: d.id == ^c.trust.id),
        set: [refs: ["refs/pull/*/merge", "refs/heads/main"]]
      )

      token = token(claims_for(c, %{"ref" => "refs/heads/main", "event_name" => "push"}))
      {:ok, %{"access_token" => credential}} = exchange(token)

      assert {:ok, claims} = Credentials.verify(credential, "ehos")
      refute Map.has_key?(claims, "ehos_environment")
      assert [%Event{details: %{"reaches" => nil}}] = rows(c)
    end

    @tag evidence: "FM-17"
    test "its credential is for no application", c do
      {:ok, %{"access_token" => credential}} = exchange(token(claims_for(c)))
      audience = "#{c.application.name}/production"
      assert Credentials.verify(credential, audience) == {:error, :wrong_audience}
    end

    test "names its application with resource when two trust the repository", c do
      other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "other3"))
      other = Repo.get!(Application, other.application_id)

      {:ok, other_trust} =
        DeploymentIdentities.trust(c.admin, other.name, %{
          "repository" => "EmpoweredHouse/ledger",
          "repository_owner_id" => 101,
          "repository_id" => c.repository_id,
          "refs" => ["refs/pull/*/merge"]
        })

      bind_role(c.grace, "ehos.platform_operator", {:application, other.id})

      # Each application that trusts the repository sees that a request named neither.
      assert exchange(token(claims_for(c))) == @refused
      assert [%Event{reason: "ambiguous_application"}] = rows(c)
      assert [%Event{reason: "ambiguous_application"}] = rows(%{trust: other_trust})

      resource = "https://ehos.test/api/v1/applications/#{c.application.name}"

      assert {:ok, %{"access_token" => credential}} =
               exchange(token(claims_for(c)), %{"resource" => resource})

      assert {:ok, %{"sub" => sub}} = Credentials.verify(credential, "ehos")
      assert sub == c.trust.id
    end
  end

  describe "an exchange refused once its repository is known to be trusted" do
    test "a ref the trust does not accept", c do
      refused_as(c, %{claims: %{"ref" => "refs/heads/main"}, reason: "ref_not_accepted"})
    end

    test "an event off the allow-list, whatever the trust accepts", c do
      refused_as(c, %{claims: %{"event_name" => "pull_request_target"}, reason: "event_refused"})
    end

    test "a token exchanged twice", c do
      token = token(claims_for(c))
      assert {:ok, _} = exchange(token)
      assert exchange(token) == @refused

      assert rows(c) |> Enum.map(& &1.outcome) |> Enum.sort() == [:allowed, :refused]
      assert Enum.any?(rows(c), &(&1.reason == "replayed"))
    end

    test "an actor no person is linked to", c do
      row =
        refused_as(c, %{
          claims: %{"actor_id" => "999999999", "actor" => "mallory"},
          reason: "actor_unknown"
        })

      assert row.details["actor"] == "mallory"
      assert row.details["actor_id"] == 999_999_999
    end

    test "one account's runs linked to nobody are one row each ten minutes, the rest counted",
         c do
      claims = %{"actor_id" => "999999999", "actor" => "mallory"}

      for _ <- 1..10 do
        assert exchange(token(claims_for(c, claims))) == @unlinked
      end

      assert [%Event{reason: "actor_unknown"}] = rows(c)
    end

    test "a person who may not deploy the application", c do
      Repo.delete_all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.grace.id)
      row = refused_as(c, %{claims: %{}, reason: "actor_not_permitted"})
      assert row.details["person"] == c.grace.id
    end

    test "a disabled person is not permitted, as D-110's \"When the exchange is refused\" says",
         c do
      Repo.update_all(from(p in Ehos.Accounts.Person, where: p.id == ^c.grace.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )

      row = refused_as(c, %{claims: %{}, reason: "actor_not_permitted"})
      assert row.details["person"] == c.grace.id
    end

    test "a link removed is none", c do
      Repo.update_all(from(g in GitHubAccount, where: g.person_id == ^c.grace.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      refused_as(c, %{claims: %{}, reason: "actor_unknown"})
    end
  end

  describe "a trust that narrows" do
    setup c do
      {:ok, _} = DeploymentIdentities.untrust(c.admin, c.application.name, c.trust.id)

      {:ok, trust} =
        DeploymentIdentities.trust(c.admin, c.application.name, %{
          "repository" => "EmpoweredHouse/ledger",
          "repository_owner_id" => 101,
          "repository_id" => c.repository_id,
          "refs" => ["refs/heads/*"],
          "environments" => ["Preview"],
          "ref_protected" => true,
          "workflow" => ".github/workflows/preview.yml"
        })

      %{trust: trust}
    end

    defp narrowed(changes) do
      Map.merge(
        %{
          "ref" => "refs/heads/main",
          "event_name" => "push",
          "environment" => "preview",
          "ref_protected" => "true",
          "job_workflow_ref" =>
            "EmpoweredHouse/ledger/.github/workflows/preview.yml@refs/heads/main"
        },
        changes
      )
    end

    test "accepts what it names, its environment regardless of case", c do
      assert {:ok, _} = exchange(token(claims_for(c, narrowed(%{}))))
    end

    test "refuses another environment, an unprotected ref, another workflow", c do
      for {changes, reason} <- [
            {%{"environment" => "production"}, "environment_not_accepted"},
            {%{"environment" => nil}, "environment_not_accepted"},
            {%{"ref_protected" => "false"}, "ref_not_protected"},
            {%{
               "job_workflow_ref" =>
                 "EmpoweredHouse/ledger/.github/workflows/other.yml@refs/heads/main"
             }, "workflow_not_accepted"},
            # The same path, called from another repository's workflow.
            {%{
               "job_workflow_ref" =>
                 "Elsewhere/tools/.github/workflows/preview.yml@refs/heads/main"
             }, "workflow_not_accepted"},
            {%{"ref" => "refs/heads/release/1"}, "ref_not_accepted"}
          ] do
        assert exchange(token(claims_for(c, narrowed(changes)))) == @refused

        assert Enum.any?(rows(c), &(&1.reason == reason)), "#{inspect(changes)}: no #{reason}"
      end
    end
  end

  describe "what a token names" do
    test "a repository transferred to another owner, which keeps its id, is a stranger", c do
      assert exchange(token(claims_for(c, %{"repository_owner_id" => "999"}))) == @refused

      assert rows(c) == []
    end

    test "a long branch is matched whole, and kept cut in the row", c do
      {:ok, _} = DeploymentIdentities.untrust(c.admin, c.application.name, c.trust.id)

      {:ok, trust} =
        DeploymentIdentities.trust(c.admin, c.application.name, %{
          "repository" => "EmpoweredHouse/ledger",
          "repository_owner_id" => 101,
          "repository_id" => c.repository_id,
          "refs" => ["refs/heads/*"]
        })

      branch = "refs/heads/" <> String.duplicate("b", 240)

      claims =
        claims_for(c, %{
          "event_name" => "push",
          "ref" => branch,
          "job_workflow_ref" => "EmpoweredHouse/ledger/.github/workflows/preview.yml@" <> branch
        })

      assert {:ok, _} = exchange(token(claims))
      assert [row] = rows(%{trust: trust})
      assert row.details["ref"] == branch
      assert byte_size(row.details["job_workflow_ref"]) == 255
    end

    test "an environment that Unicode folds into the trust's is not it", c do
      {:ok, _} = DeploymentIdentities.untrust(c.admin, c.application.name, c.trust.id)

      {:ok, trust} =
        DeploymentIdentities.trust(c.admin, c.application.name, %{
          "repository" => "EmpoweredHouse/ledger",
          "repository_owner_id" => 101,
          "repository_id" => c.repository_id,
          "refs" => ["refs/pull/*/merge"],
          "environments" => ["k8s"]
        })

      # The Kelvin sign, U+212A, which String.downcase/1 makes a "k".
      assert exchange(token(claims_for(c, %{"environment" => "\u212A8s"}))) == @refused

      assert [%Event{reason: "environment_not_accepted"}] = rows(%{trust: trust})
      assert {:ok, _} = exchange(token(claims_for(c, %{"environment" => "K8S"})))
    end
  end

  describe "refused before its repository is known to be trusted" do
    test "a forged, expired, foreign or untrusted token leaves no row of its own", c do
      other_key = JOSE.JWK.generate_key({:rsa, 2048})
      now = System.os_time(:second)

      for token <- [
            token(claims_for(c), other_key),
            token(claims_for(c, %{"exp" => now - 120})),
            token(claims_for(c, %{"aud" => "https://github.com/EmpoweredHouse"})),
            token(claims_for(c, %{"repository_id" => "1"})),
            "not a token"
          ] do
        assert exchange(token) == @refused
      end

      assert rows(c) == []
    end

    test "a request that is not a token exchange of GitHub's is told so", c do
      token = token(claims_for(c))

      assert exchange(token, %{"client_id" => "ehosctl"}) ==
               {:error, 401, "invalid_client", "a token exchange names client_id github-actions"}

      assert exchange(token, %{"client_assertion" => "x", "client_assertion_type" => "y"}) ==
               {:error, 401, "invalid_client", "a token exchange sends no client authentication"}

      assert exchange(token, %{"subject_token_type" => "urn:ietf:params:oauth:token-type:jwt"}) ==
               {:error, 400, "invalid_request",
                "subject_token_type must be urn:ietf:params:oauth:token-type:id_token"}

      assert exchange(token, %{"audience" => "ledger/production"}) ==
               {:error, 400, "invalid_target", "audience must be #{Credentials.ehos_audience()}"}

      assert exchange(nil) == {:error, 400, "invalid_request", "subject_token is required"}
      assert rows(c) == []
    end
  end

  test "a repository's exchanges past sixty a minute are refused, the first of them recorded",
       c do
    for _ <- 1..60, do: assert({:ok, _} = exchange(token(claims_for(c))))

    for _ <- 1..5,
        do: assert({:error, 429, "slow_down", _} = exchange(token(claims_for(c))))

    assert [_one] = Enum.filter(rows(c), &(&1.reason == "rate_limited"))
  end

  test "refused requests count toward the limit, so a loop of them writes no row each", c do
    token = token(claims_for(c, %{"ref" => "refs/heads/main"}))

    for _ <- 1..70, do: exchange(token)

    assert length(rows(c)) == 61
  end

  test "discovery lists the grant", _c do
    assert "urn:ietf:params:oauth:grant-type:token-exchange" in SignIn.discovery()[
             "grant_types_supported"
           ]
  end
end
