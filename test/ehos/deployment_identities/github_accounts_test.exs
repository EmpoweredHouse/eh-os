defmodule Ehos.DeploymentIdentities.GitHubAccountsTest do
  # D-110 (#530): a GitHub account linked to a person deploys on their behalf, until the person or
  # a people manager removes it. D-222: a person links their account by signing in with GitHub,
  # EHOS checks it was them, and the attempts to link are pruned once past their time. GitHub is
  # Ehos.DeploymentIdentities.GitHubMock, and the installation's GitHub App GitHubAppMock (D-160).
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{GitHubAccessToken, GitHubAccount, GitHubAccounts}
  alias Ehos.DeploymentIdentities.{GitHubApp, GitHubAppMock, GitHubLinkAttempt, GitHubMock}
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  @app %GitHubApp{client_id: "Iv23liTrial0001", client_secret: "the-app-secret-0001"}
  @token "ghu_" <> String.duplicate("T0k3n", 7)
  @code "a-code-github-gave"

  # An actor linked to nobody is told how to link, and without a GitHub App who turns it on.
  @unlinked {:error, 400, "invalid_grant",
             "the GitHub account that started this run is linked to no person in EHOS, and this " <>
               "installation has no GitHub App to link it. Ask the installation administrator " <>
               "to run ehosctl upgrade --github-app"}
  @unlinked_with_app {:error, 400, "invalid_grant",
                      "the GitHub account that started this run is linked to no person in EHOS. " <>
                        "Link it in the console, on the GitHub accounts page, or run ehosctl github link"}

  setup :verify_on_exit!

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
    _bound = Ehos.Authority.bind_member(grace)
    {grace_console, grace_session} = console(grace)

    %{
      admin: admin,
      application: application,
      trust: trust,
      grace: Scope.for_person(grace),
      grace_console: grace_console,
      grace_session: grace_session,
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
    assert exchange(c) == @unlinked
    link!(c.grace, c.actor_id)

    assert {:ok, %{"access_token" => _}} = exchange(c)
    assert [%GitHubAccount{login: "grace-gh", proof: :run_claim}] = GitHubAccounts.mine(c.grace)
  end

  @tag evidence: "D-222"
  test "a people manager lists every link, and no one else does", c do
    link = link!(c.grace, c.actor_id)

    assert {:ok, [%GitHubAccount{id: id}]} = GitHubAccounts.list(c.admin)
    assert id == link.id
    assert GitHubAccounts.list(c.grace) == {:error, :forbidden}
  end

  # #2368: the card "GitHub" on a person's page.
  @tag evidence: "D-222"
  test "a people manager lists one person's links, and no one else does", c do
    link = link!(c.grace, c.actor_id)
    ada = Scope.for_person(person_fixture())
    _other = link!(ada, System.unique_integer([:positive]))

    assert {:ok, [%GitHubAccount{id: id}]} =
             GitHubAccounts.list(c.admin, person: c.grace.person.id)

    assert id == link.id
    assert GitHubAccounts.list(c.admin, person: Ecto.UUID.generate()) == {:ok, []}
    assert GitHubAccounts.list(c.grace, person: c.grace.person.id) == {:error, :forbidden}
  end

  test "a removed account no longer deploys, and only its person or a people manager removes it",
       c do
    link = link!(c.grace, c.actor_id)
    assert {:ok, _} = exchange(c)

    assert GitHubAccounts.remove(Scope.for_person(person_fixture()), link.id) ==
             {:error, :forbidden}

    assert {:ok, removed} = GitHubAccounts.remove(c.grace, link.id)
    assert removed.removed_at
    assert exchange(c) == @unlinked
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

  describe "linking an account by signing in with GitHub" do
    @describetag evidence: "D-222"

    test "links the account of the person who signed in, revokes the grant and mails them", c do
      mock_app()
      mock_mail_enabled(true)
      started = start!(c)

      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert {:ok, %{account: account, grant_left: false}} = finish(c, started)

      assert %GitHubAccount{github_id: github_id, login: "grace-gh", proof: :github_sign_in} =
               account

      assert github_id == c.actor_id
      assert GitHubAccounts.mine(c.grace) == [account]
      assert {:ok, %{"access_token" => _}} = exchange(c)

      assert {:ok, %{outcome: :linked, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, started.id)

      assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject, details: details}] =
               rows("github_account.link")

      assert {actor, subject} == {c.grace.person.id, c.grace.person.id}

      assert details == %{
               "attempt" => started.id,
               "github_id" => c.actor_id,
               "login" => "grace-gh",
               "proof" => "github_sign_in"
             }

      assert_received {:email, %Swoosh.Email{subject: subject, to: [{_, to}]}}
      assert subject =~ "The GitHub account grace-gh is linked to you"
      assert to == c.grace.person.email
    end

    test "sends the browser to GitHub with the state and the PKCE challenge of its verifier", c do
      mock_app()
      started = start!(c)

      %URI{host: "github.com", path: "/login/oauth/authorize", query: query} =
        URI.parse(started.redirect.url)

      query = URI.decode_query(query)

      assert query == %{
               "client_id" => @app.client_id,
               "redirect_uri" => Ehos.Console.url() <> "/github-accounts/callback",
               "state" => started.redirect.state,
               "code_challenge" =>
                 Base.url_encode64(:crypto.hash(:sha256, started.redirect.verifier),
                   padding: false
                 ),
               "code_challenge_method" => "S256"
             }

      assert {:ok, %{outcome: :waiting, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, started.id)
    end

    test "a callback opened in another person's session is refused, and then in its own too", c do
      mock_app()
      started = start!(c)
      bob = person_fixture()
      {bob_console, bob_session} = console(bob)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               bob_session
             ) == {:error, :not_yours, true}

      assert finish(c, started) == {:error, :not_yours, true}
      assert GitHubAccounts.mine(bob_console) == []
      assert GitHubAccounts.mine(c.grace) == []

      assert [
               %Event{
                 outcome: :refused,
                 reason: "not_yours",
                 actor_id: bob_id,
                 subject_id: grace_id
               },
               %Event{outcome: :refused, reason: "not_yours", actor_id: grace_again}
             ] =
               "github_account.link" |> rows() |> Enum.sort_by(&(&1.actor_id != bob.id))

      assert {bob_id, grace_id, grace_again} == {bob.id, c.grace.person.id, c.grace.person.id}
      # Her own callback told her the advice, so the page does not tell it again.
      assert GitHubAccounts.notices(c.grace) == []

      assert {:ok, %{outcome: :not_yours, revoke_failed: true}} =
               GitHubAccounts.attempt(c.grace, started.id)
    end

    test "a code another person's session brings back leaves the notice to the attempt's person",
         c do
      mock_app()
      started = start!(c)
      bob = person_fixture()
      {_bob_console, bob_session} = console(bob)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               bob_session
             ) == {:error, :not_yours, true}

      assert [%{id: id, outcome: :not_yours, revoke_failed: true}] =
               GitHubAccounts.notices(c.grace)

      assert id == started.id
    end

    test "a code that comes back for an attempt a newer start replaced leaves its notice", c do
      mock_app()
      replaced = start!(c)
      _newer = start!(c)

      assert GitHubAccounts.finish(
               replaced.redirect.state,
               {:code, @code},
               replaced.redirect.verifier,
               nil
             ) == {:error, :not_signed_in, true}

      assert [%{id: id, outcome: :not_yours, revoke_failed: true}] =
               GitHubAccounts.notices(c.grace)

      assert id == replaced.id
    end

    test "a callback of no attempt of the person leaves each of their notices unseen", c do
      mock_app()
      now = DateTime.utc_now(:second)
      notice = attempt!(c.grace.person, revoke_failed: true, expires_at: now)
      bob = person_fixture()
      _bound = Ehos.Authority.bind_member(bob)
      {bob_console, bob_session} = console(bob)
      {:ok, bobs} = GitHubAccounts.start(bob_console, session: bob_session)

      assert GitHubAccounts.finish("no-such-state", {:code, @code}, "v", c.grace_session) ==
               {:error, :not_yours, true}

      assert GitHubAccounts.finish(
               bobs.redirect.state,
               {:code, @code},
               bobs.redirect.verifier,
               c.grace_session
             ) == {:error, :not_yours, true}

      assert [%{id: id, revoke_failed: true}] = GitHubAccounts.notices(c.grace)
      assert id == notice.id
    end

    test "a used, expired or unknown state, and a wrong verifier, are refused before GitHub", c do
      mock_app()
      used = start!(c)
      mock_exchange_code(used.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)
      assert {:ok, _linked} = finish(c, used)
      assert finish(c, used) == {:error, :not_yours, true}

      expired = start!(c)

      GitHubLinkAttempt
      |> Repo.get!(expired.id)
      |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1))
      |> Repo.update!()

      assert finish(c, expired) == {:error, :not_yours, true}

      wrong = start!(c)

      assert GitHubAccounts.finish(
               wrong.redirect.state,
               {:code, @code},
               "another-verifier-#{System.unique_integer([:positive])}",
               c.grace_session
             ) == {:error, :not_yours, true}

      assert GitHubAccounts.finish("no-such-state", {:code, @code}, "v", c.grace_session) ==
               {:error, :not_yours, true}

      assert {:ok, %{outcome: :not_yours}} = GitHubAccounts.attempt(c.grace, expired.id)
      assert {:ok, %{outcome: :not_yours}} = GitHubAccounts.attempt(c.grace, wrong.id)
      assert length(Enum.filter(rows("github_account.link"), &(&1.reason == "not_yours"))) == 4
    end

    test "a callback with no console session ends its state, records nothing, and leaves the notice",
         c do
      mock_app()
      started = start!(c)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               nil
             ) ==
               {:error, :not_signed_in, true}

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               "not-a-session"
             ) ==
               {:error, :not_signed_in, true}

      assert rows("github_account.link") == []

      assert [%{id: id, outcome: :not_yours, revoke_failed: true}] =
               GitHubAccounts.notices(c.grace)

      assert id == started.id
      assert finish(c, started) == {:error, :not_yours, true}
    end

    test "a code that comes back past its attempt's time with no session leaves the notice", c do
      mock_app()
      started = start!(c)

      GitHubLinkAttempt
      |> Repo.get!(started.id)
      |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1))
      |> Repo.update!()

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               nil
             ) ==
               {:error, :not_signed_in, true}

      assert [%{id: id, outcome: :not_yours, revoke_failed: true}] =
               GitHubAccounts.notices(c.grace)

      assert id == started.id
    end

    test "a person who declines on GitHub is refused as denied, and nothing is sent to GitHub",
         c do
      mock_app()
      started = start!(c)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:error, "access_denied"},
               started.redirect.verifier,
               c.grace_session
             ) == {:error, :denied, false}

      assert {:ok, %{outcome: :denied, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, started.id)

      assert [%Event{reason: "denied"}] = rows("github_account.link")
    end

    test "GitHub that does not answer, or names no valid user, refuses as github_unavailable",
         c do
      mock_app()
      down = start!(c)
      mock_exchange_code(down.redirect.verifier, {:error, :github_unavailable})
      assert finish(c, down) == {:error, :github_unavailable, true}

      refused = start!(c)
      mock_exchange_code(refused.redirect.verifier, {:error, :code_refused})
      assert finish(c, refused) == {:error, :not_yours, true}

      nobody = start!(c)
      mock_exchange_code(nobody.redirect.verifier, {:ok, access_token()})
      mock_user({:error, :github_unavailable})
      mock_revoke_grant(:ok)
      assert finish(c, nobody) == {:error, :github_unavailable, false}

      # Each answer told the advice of its own grant, so the page does not tell it again.
      assert GitHubAccounts.notices(c.grace) == []

      assert {:ok, %{outcome: :github_unavailable, revoke_failed: true}} =
               GitHubAccounts.attempt(c.grace, down.id)

      assert {:ok, %{outcome: :github_unavailable, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, nobody.id)

      assert GitHubAccounts.mine(c.grace) == []
    end

    test "a revocation that fails still links, logs no token, and tells the advice once", c do
      mock_app()
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant({:error, :github_unavailable})

      log = capture_log(fn -> assert {:ok, %{grant_left: true}} = finish(c, started) end)

      assert log =~ "GitHub did not revoke the grant"
      refute log =~ @token
      refute log =~ @code
      refute log =~ started.redirect.verifier

      # The callback's answer told it, so the page does not tell it again.
      assert GitHubAccounts.notices(c.grace) == []

      assert {:ok, %{outcome: :linked, revoke_failed: true}} =
               GitHubAccounts.attempt(c.grace, started.id)

      for table <- ["github_link_attempts", "github_accounts", "audit_events"] do
        %{rows: rows} = Repo.query!("SELECT row_to_json(t)::text FROM #{table} t")
        dump = Enum.join(List.flatten(rows))
        refute dump =~ @token, "#{table} holds the token"
        refute dump =~ @code, "#{table} holds the code"
        refute dump =~ started.redirect.verifier, "#{table} holds the verifier"
      end
    end

    test "a person keeps the 5 newest notices of a grant left on GitHub", c do
      mock_app()
      now = DateTime.utc_now(:second)

      notices =
        for minutes <- 1..7 do
          attempt!(c.grace.person,
            outcome: :linked,
            revoke_failed: true,
            exchange_started_at: now,
            expires_at: now,
            inserted_at: DateTime.add(now, -minutes, :minute)
          )
        end

      _started = start!(c)

      assert c.grace |> GitHubAccounts.notices() |> Enum.map(& &1.id) ==
               notices |> Enum.take(4) |> Enum.map(& &1.id)
    end

    test "an account another person holds is refused as already_linked", c do
      mock_app()
      other = person_fixture()

      Repo.insert!(%GitHubAccount{
        person_id: other.id,
        github_id: c.actor_id,
        login: "grace-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :github_sign_in
      })

      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert finish(c, started) == {:error, :already_linked, false}
      assert GitHubAccounts.mine(c.grace) == []
      assert [%Event{outcome: :refused, reason: "already_linked"}] = rows("github_account.link")

      assert {:ok, %{outcome: :already_linked}} = GitHubAccounts.attempt(c.grace, started.id)
    end

    test "a link refused after a revocation that failed tells the advice in its answer", c do
      mock_app()

      Repo.insert!(%GitHubAccount{
        person_id: person_fixture().id,
        github_id: c.actor_id,
        login: "grace-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :github_sign_in
      })

      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant({:error, :github_unavailable})

      capture_log(fn -> assert finish(c, started) == {:error, :already_linked, true} end)
      assert GitHubAccounts.notices(c.grace) == []
    end

    test "a person disabled while GitHub answered is refused as not_permitted", c do
      mock_app()
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})

      expect(GitHubMock, :user, fn _token, _opts ->
        {:ok, _disabled} = Accounts.disable_person(c.admin, c.grace.person)
        {:ok, %{id: c.actor_id, login: "grace-gh"}}
      end)

      mock_revoke_grant(:ok)

      assert finish(c, started) == {:error, :not_permitted, false}
      assert Repo.all(GitHubAccount) == []
      assert [%Event{reason: "not_permitted"}] = rows("github_account.link")
    end

    test "a person's refused links past 60 a minute are refused unrecorded", c do
      mock_app()

      deny_recorded_refusals()

      started = start!(c)

      assert finish(c, %{started | redirect: %{started.redirect | state: "unknown"}}) ==
               {:error, :not_yours, true}

      assert rows("github_account.link") == []
    end

    test "the first valid answer removes every link a claim proved, once, even when refused", c do
      mock_app()
      ada = person_fixture()
      claimed = link!(Scope.for_person(ada), c.actor_id)
      other_claim = link!(Scope.for_person(ada), c.actor_id + 1)

      Repo.insert!(%GitHubAccount{
        person_id: ada.id,
        github_id: c.actor_id + 2,
        login: "ada-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :github_sign_in
      })

      disabled = start!(c)
      mock_exchange_code(disabled.redirect.verifier, {:ok, access_token()})

      expect(GitHubMock, :user, fn _token, _opts ->
        {:ok, _disabled} = Accounts.disable_person(c.admin, c.grace.person)
        {:ok, %{id: c.actor_id, login: "grace-gh"}}
      end)

      mock_revoke_grant(:ok)
      assert finish(c, disabled) == {:error, :not_permitted, false}

      assert Repo.get!(GitHubAccount, claimed.id).removed_at
      assert Repo.get!(GitHubAccount, other_claim.id).removed_at
      assert [%GitHubAccount{proof: :github_sign_in}] = GitHubAccounts.mine(Scope.for_person(ada))

      removals = rows("github_account.remove")

      assert Enum.map(removals, &{&1.via, &1.actor_id, &1.details["reason"]}) ==
               [
                 {:governance, nil, "not_proven_by_github"},
                 {:governance, nil, "not_proven_by_github"}
               ]

      assert Enum.sort(Enum.map(removals, & &1.details["account"])) ==
               Enum.sort([claimed.id, other_claim.id])

      _bound = Ehos.Authority.bind_member(ada)
      {_ada_console, ada_session} = console(ada)

      {:ok, again} =
        GitHubAccounts.start(
          Scope.for_person(elem(Accounts.get_person_by_session_token(ada_session), 0)),
          session: ada_session
        )

      mock_exchange_code(again.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert {:ok, %{account: %GitHubAccount{person_id: ada_id}}} =
               GitHubAccounts.finish(
                 again.redirect.state,
                 {:code, @code},
                 again.redirect.verifier,
                 ada_session
               )

      assert ada_id == ada.id
      assert length(rows("github_account.remove")) == 2
    end

    test "a person relinking their own claimed account keeps one link, its login brought up to date",
         c do
      mock_app()
      link!(c.grace, c.actor_id)
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-renamed"}})
      mock_revoke_grant(:ok)

      assert {:ok, _linked} = finish(c, started)

      assert [%GitHubAccount{login: "grace-renamed", proof: :github_sign_in}] =
               GitHubAccounts.mine(c.grace)

      again = start!(c)
      mock_exchange_code(again.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-again"}})
      mock_revoke_grant(:ok)

      assert {:ok, _linked} = finish(c, again)
      assert [%GitHubAccount{login: "grace-again"}] = GitHubAccounts.mine(c.grace)
    end

    test "an installation without a GitHub App refuses as no_github_app and keeps D-110's links",
         c do
      link = link!(c.grace, c.actor_id)
      expect(GitHubAppMock, :app, fn -> :none end)

      assert GitHubAccounts.start(c.grace_console, session: c.grace_session) ==
               {:error, :no_github_app}

      assert [%Event{reason: "no_github_app"}] = rows("github_account.link")
      assert GitHubAccounts.mine(c.grace) == [link]
      assert {:ok, %{"access_token" => _}} = exchange(c)
    end

    test "an unlinked actor is told to link the account where the installation has a GitHub App",
         c do
      mock_app()
      assert exchange(c) == @unlinked_with_app
    end

    test "a console start needs a sign-in within ten minutes, and a person who may open the console",
         c do
      mock_app()

      stale = %{
        c.grace_console.person
        | authenticated_at: DateTime.add(DateTime.utc_now(:second), -11, :minute)
      }

      assert GitHubAccounts.start(Scope.for_person(stale), session: c.grace_session) ==
               {:error, :sign_in_again}

      outsider = person_fixture()

      assert GitHubAccounts.start(Scope.for_person(outsider), session: nil) ==
               {:error, :forbidden}

      assert GitHubAccounts.start(nil, session: nil) == {:error, :forbidden}

      assert [%Event{reason: "missing_capability", capability: "ehos.console.use"}, _nil_scope] =
               rows("github_account.link") |> Enum.sort_by(&is_nil(&1.actor_id))
    end

    test "a new start ends the live attempt before it, an expired one included", c do
      mock_app()
      now = DateTime.utc_now(:second)
      expired = attempt!(c.grace.person, outcome: nil, expires_at: DateTime.add(now, -1))
      started = start!(c)

      assert {:ok, %{outcome: :not_yours}} = GitHubAccounts.attempt(c.grace, expired.id)
      assert {:ok, %{outcome: :waiting}} = GitHubAccounts.attempt(c.grace, started.id)

      sent = start!(c)

      GitHubLinkAttempt
      |> Repo.get!(sent.id)
      |> Ecto.Changeset.change(exchange_started_at: now, revoke_failed: true)
      |> Repo.update!()

      next = start!(c)

      assert {:ok, %{outcome: :waiting, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, sent.id)

      assert {:ok, %{outcome: :waiting}} = GitHubAccounts.attempt(c.grace, next.id)

      GitHubLinkAttempt
      |> Repo.get!(sent.id)
      |> Ecto.Changeset.change(expires_at: DateTime.add(now, -1))
      |> Repo.update!()

      assert {:ok, %{outcome: :github_unavailable, revoke_failed: true}} =
               GitHubAccounts.attempt(c.grace, sent.id)
    end

    test "a start while an exchange runs leaves its attempt waiting for the exchange's outcome",
         c do
      mock_app()
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})

      expect(GitHubMock, :user, fn _token, _opts ->
        send(self(), {:next, start!(c)})
        send(self(), {:meanwhile, GitHubAccounts.attempt(c.grace, started.id)})
        {:ok, %{id: c.actor_id, login: "grace-gh"}}
      end)

      mock_revoke_grant(:ok)

      assert {:ok, %{grant_left: false}} = finish(c, started)
      assert_received {:next, next}
      assert_received {:meanwhile, {:ok, %{outcome: :waiting, revoke_failed: false}}}

      assert {:ok, %{outcome: :linked, revoke_failed: false}} =
               GitHubAccounts.attempt(c.grace, started.id)

      assert {:ok, %{outcome: :waiting}} = GitHubAccounts.attempt(c.grace, next.id)
    end

    test "a callback of an attempt whose code went to GitHub is refused, and leaves it to its exchange",
         c do
      mock_app()
      started = start!(c)

      GitHubLinkAttempt
      |> Repo.get!(started.id)
      |> Ecto.Changeset.change(
        exchange_started_at: DateTime.utc_now(:second),
        revoke_failed: true
      )
      |> Repo.update!()

      assert finish(c, started) == {:error, :not_yours, true}
      assert {:ok, %{outcome: :waiting}} = GitHubAccounts.attempt(c.grace, started.id)
    end

    test "a callback in another console session of the same person is refused", c do
      mock_app()
      started = start!(c)
      {_console, other_session} = console(c.grace_console.person)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               other_session
             ) == {:error, :not_yours, true}
    end

    test "an attempt bound to another person's session is refused in that session", c do
      mock_app()
      bob = person_fixture()
      {_bob_console, bob_session} = console(bob)
      {:ok, started} = GitHubAccounts.start(c.grace_console, session: bob_session)

      assert GitHubAccounts.finish(
               started.redirect.state,
               {:code, @code},
               started.redirect.verifier,
               bob_session
             ) == {:error, :not_yours, true}

      assert GitHubAccounts.mine(c.grace) == []
    end

    test "a code refused in its own person's browser tells them the notice of their grant", c do
      mock_app()
      expired = start!(c)

      GitHubLinkAttempt
      |> Repo.get!(expired.id)
      |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1))
      |> Repo.update!()

      assert finish(c, expired) == {:error, :not_yours, true}
      assert GitHubAccounts.notices(c.grace) == []

      assert {:ok, %{outcome: :not_yours, revoke_failed: true}} =
               GitHubAccounts.attempt(c.grace, expired.id)
    end

    test "a person links an account that a claim linked to someone else", c do
      mock_app()
      ada = person_fixture()
      claimed = link!(Scope.for_person(ada), c.actor_id)
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert {:ok, %{account: %GitHubAccount{person_id: person_id}}} = finish(c, started)
      assert person_id == c.grace.person.id
      assert Repo.get!(GitHubAccount, claimed.id).removed_at
    end

    test "a refused link in the decision past 60 a minute is refused unrecorded", c do
      mock_app()
      deny_recorded_refusals()

      Repo.insert!(%GitHubAccount{
        person_id: person_fixture().id,
        github_id: c.actor_id,
        login: "grace-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :github_sign_in
      })

      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert finish(c, started) == {:error, :already_linked, false}
      assert rows("github_account.link") == []
    end

    test "a person whose last role went while GitHub answered is refused as not_permitted", c do
      mock_app()
      started = start!(c)
      mock_exchange_code(started.redirect.verifier, {:ok, access_token()})

      expect(GitHubMock, :user, fn _token, _opts ->
        Repo.delete_all(
          from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.grace.person.id
        )

        {:ok, %{id: c.actor_id, login: "grace-gh"}}
      end)

      mock_revoke_grant(:ok)

      assert finish(c, started) == {:error, :not_permitted, false}
      assert Repo.all(GitHubAccount) == []

      assert [
               %Event{
                 reason: "missing_capability",
                 capability: "ehos.console.use"
               }
             ] =
               rows("github_account.link")

      assert {:ok, %{outcome: :not_permitted}} = GitHubAccounts.attempt(c.grace, started.id)
    end

    test "a GitHub App removed meanwhile refuses the callback and the take as no_github_app", c do
      stub(GitHubAppMock, :app, fn -> @app end)
      started = start!(c)
      stub(GitHubAppMock, :app, fn -> :none end)
      assert finish(c, started) == {:error, :no_github_app, true}

      stub(GitHubAppMock, :app, fn -> @app end)
      {:ok, %{id: id}} = GitHubAccounts.start(c.grace, session: nil)
      stub(GitHubAppMock, :app, fn -> :none end)
      assert GitHubAccounts.take(c.grace_console, id, c.grace_session) == {:error, :no_github_app}
      assert {:ok, %{outcome: :no_github_app}} = GitHubAccounts.attempt(c.grace, id)
    end

    test "a person's starts past 10 a minute are refused as too_many_attempts", c do
      mock_app()

      stub(Ehos.RateLimitMock, :hit, fn
        "github_link_start:" <> _, 60_000, 10, 1 -> {:deny, 1_000}
        key, window, limit, cost -> Ehos.RateLimitImpl.hit(key, window, limit, cost)
      end)

      assert GitHubAccounts.start(c.grace_console, session: c.grace_session) ==
               {:error, :too_many_attempts}

      assert Repo.all(GitHubLinkAttempt) == []
      assert [%Event{reason: "too_many_attempts"}] = rows("github_account.link")
    end

    test "a person disabled after the first check of a start is refused under the lock", c do
      mock_app()

      stub(Ehos.RateLimitMock, :hit, fn
        "github_link_start:" <> _ = key, window, limit, cost ->
          {:ok, _disabled} = Accounts.disable_person(c.admin, c.grace.person)
          Ehos.RateLimitImpl.hit(key, window, limit, cost)

        key, window, limit, cost ->
          Ehos.RateLimitImpl.hit(key, window, limit, cost)
      end)

      assert GitHubAccounts.start(c.grace_console, session: c.grace_session) ==
               {:error, :not_permitted}

      assert Repo.all(GitHubLinkAttempt) == []
      assert [%Event{reason: "not_permitted"}] = rows("github_account.link")
    end

    test "an attempt's outcome is its own person's only", c do
      mock_app()
      started = start!(c)
      other = Scope.for_person(person_fixture())

      assert GitHubAccounts.attempt(other, started.id) == {:error, :not_found}
      assert GitHubAccounts.attempt(c.grace, "not-an-id") == {:error, :not_found}
      assert GitHubAccounts.attempt(nil, started.id) == {:error, :not_found}
    end
  end

  describe "an attempt ehosctl started" do
    @describetag evidence: "D-222"

    test "is taken by a console session of its person, and then finished there", c do
      mock_app()
      assert {:ok, %{id: id, redirect: nil}} = GitHubAccounts.start(c.grace, session: nil)
      assert {:ok, taken} = GitHubAccounts.take(c.grace_console, id, c.grace_session)
      assert taken.id == id

      mock_exchange_code(taken.redirect.verifier, {:ok, access_token()})
      mock_user({:ok, %{id: c.actor_id, login: "grace-gh"}})
      mock_revoke_grant(:ok)

      assert {:ok, _linked} = finish(c, taken)
      assert {:ok, %{outcome: :linked}} = GitHubAccounts.attempt(c.grace, id)
    end

    test "opened in another person's console session is refused, recorded once a person, and ended",
         c do
      mock_app()
      assert {:ok, %{id: id}} = GitHubAccounts.start(c.grace, session: nil)
      bob = person_fixture()
      _bound = Ehos.Authority.bind_member(bob)
      {bob_console, bob_session} = console(bob)

      assert GitHubAccounts.take(bob_console, id, bob_session) == {:error, :not_yours}
      assert GitHubAccounts.take(bob_console, id, bob_session) == {:error, :not_yours}
      assert GitHubAccounts.take(c.grace_console, id, c.grace_session) == {:error, :not_yours}
      assert GitHubAccounts.take(c.grace_console, id, c.grace_session) == {:error, :not_yours}
      assert {:ok, %{outcome: :not_yours}} = GitHubAccounts.attempt(c.grace, id)

      # One refusal for each person, also for the one who came after it ended.
      assert [bob_id, grace_id] =
               "github_account.link"
               |> rows()
               |> Enum.map(& &1.actor_id)
               |> Enum.sort_by(&(&1 != bob.id))

      assert {bob_id, grace_id} == {bob.id, c.grace.person.id}
    end

    test "needs a sign-in within ten minutes to be taken", c do
      mock_app()
      assert {:ok, %{id: id}} = GitHubAccounts.start(c.grace, session: nil)

      stale = %{
        c.grace_console.person
        | authenticated_at: DateTime.add(DateTime.utc_now(:second), -11, :minute)
      }

      assert GitHubAccounts.take(Scope.for_person(stale), id, c.grace_session) ==
               {:error, :sign_in_again}

      assert {:ok, %{outcome: :waiting}} = GitHubAccounts.attempt(c.grace, id)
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

  # A console session of `person`, as the console's sign-in gives it: its scope and its token.
  defp console(person) do
    session = Accounts.generate_person_session_token(person)
    {signed_in, _inserted_at} = Accounts.get_person_by_session_token(session)
    {Scope.for_person(signed_in), session}
  end

  defp start!(c) do
    {:ok, started} = GitHubAccounts.start(c.grace_console, session: c.grace_session)
    started
  end

  defp finish(c, started) do
    GitHubAccounts.finish(
      started.redirect.state,
      {:code, @code},
      started.redirect.verifier,
      c.grace_session
    )
  end

  defp access_token, do: %GitHubAccessToken{value: @token}

  defp mock_app, do: stub(GitHubAppMock, :app, fn -> @app end)

  defp mock_mail_enabled(enabled?),
    do: stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> enabled? end)

  defp mock_exchange_code(verifier, result) do
    expect(GitHubMock, :exchange_code, fn @code, ^verifier, redirect_uri, @app, _opts ->
      assert redirect_uri == Ehos.Console.url() <> "/github-accounts/callback"
      result
    end)
  end

  defp mock_user(result),
    do: expect(GitHubMock, :user, fn %GitHubAccessToken{}, _opts -> result end)

  defp mock_revoke_grant(result),
    do: expect(GitHubMock, :revoke_grant, fn %GitHubAccessToken{}, @app, _opts -> result end)

  # D-169: a person past their bound of recorded refusals of a link.
  defp deny_recorded_refusals do
    stub(Ehos.RateLimitMock, :hit, fn
      "github_account.link_refused_in_decision:" <> _, _window, 60, 1 -> {:deny, 1_000}
      key, window, limit, cost -> Ehos.RateLimitImpl.hit(key, window, limit, cost)
    end)
  end
end
