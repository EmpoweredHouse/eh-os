defmodule EhosWeb.GitHubAccountsLiveTest do
  # D-110 (#530): GitHub accounts in the console, through Ehos.DeploymentIdentities.GitHubAccounts
  # as the API goes (P-4): a person claims theirs from a refused run, and a people manager who is
  # not them confirms it, or they themselves when nobody else may (D-152).
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    repository_id = System.unique_integer([:positive])

    {:ok, _trust} =
      DeploymentIdentities.trust(Scope.for_person(administrator), application.name, %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => repository_id,
        "refs" => ["refs/pull/*/merge"]
      })

    grace = person_fixture()
    bind_role(grace, "ehos.platform_operator", {:application, application.id})

    {:error, 400, _, _} =
      SignIn.token(%{
        "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id" => "github-actions",
        "subject_token" => token(claims(%{"repository_id" => to_string(repository_id)})),
        "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
        "audience" => "ehos"
      })

    %{administrator: administrator, grace: grace}
  end

  test "a person claims a run's account, and a people manager confirms it", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

    assert has_element?(view, "#no-accounts")
    refute has_element?(view, "#waiting")
    assert has_element?(view, "#my-github-accounts-explained", "deploy on your behalf")
    assert has_element?(view, "#claimable-explained", "Claim the one that is yours")
    [button] = view |> element("#claimable-runs button") |> render() |> List.wrap()
    assert button =~ "It is mine"

    view |> element("#claimable-runs button") |> render_click()
    assert [%GitHubAccount{id: id, confirmed_at: nil}] = Repo.all(GitHubAccount)
    assert has_element?(view, "#no-claimable")

    {:ok, manager, _html} =
      live(log_in_person(build_conn(), c.administrator), ~p"/github-accounts")

    assert has_element?(manager, "#confirm-#{id}")
    assert has_element?(manager, "#waiting-explained", "nobody confirms their own")
    manager |> element("#confirm-#{id}") |> render_click()
    assert Repo.get!(GitHubAccount, id).confirmed_by_id == c.administrator.id
    assert has_element?(manager, "#no-waiting")
  end

  # #1094: anyone signed in reaches it from the menu, and a people manager from People too.
  test "the menu leads to it, and People tells a people manager the claims waiting", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/me")
    assert has_element?(view, "#nav-github-accounts[href='/github-accounts']")

    {:ok, view, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    refute has_element?(view, "#github-claims")

    {:ok, grace, _html} = live(log_in_person(build_conn(), c.grace), ~p"/github-accounts")
    grace |> element("#claimable-runs button") |> render_click()

    {:ok, view, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    assert has_element?(view, "#github-claims", "A GitHub account someone claimed waits")

    assert has_element?(
             view,
             "#github-claims a#review-github-claims[href='/github-accounts#waiting']"
           )
  end

  test "People does not count a people manager's own claim, which another may confirm", c do
    bind_role(c.grace, "ehos.administrator")
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/github-accounts")
    view |> element("#claimable-runs button") |> render_click()
    [%GitHubAccount{id: id}] = Repo.all(GitHubAccount)
    refute has_element?(view, "#confirm-#{id}")

    {:ok, view, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    refute has_element?(view, "#github-claims")
  end

  # D-152 (#1092): an installation of one person links its own account.
  @tag evidence: "D-152"
  test "the only people manager confirms their own claim, and People counts it", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/github-accounts")
    view |> element("#claimable-runs button") |> render_click()
    [%GitHubAccount{id: id}] = Repo.all(GitHubAccount)

    {:ok, people, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    assert has_element?(people, "#github-claims")

    view |> element("#confirm-#{id}") |> render_click()
    assert Repo.get!(GitHubAccount, id).confirmed_by_id == c.administrator.id
  end

  @tag evidence: "D-152"
  test "People counts a people manager's own claim once the other is disabled, and not after",
       c do
    bind_role(c.grace, "ehos.administrator")
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/github-accounts")
    view |> element("#claimable-runs button") |> render_click()

    {:ok, people, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    refute has_element?(people, "#github-claims")

    render_click(people, "disable", %{"id" => c.grace.id})
    assert has_element?(people, "#github-claims")

    render_click(people, "enable", %{"id" => c.grace.id})
    refute has_element?(people, "#github-claims")
  end
end
