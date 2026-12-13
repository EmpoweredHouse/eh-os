defmodule EhosWeb.GitHubAccountsLiveTest do
  # D-110 (#530): GitHub accounts in the console, through Ehos.DeploymentIdentities.GitHubAccounts
  # as the API goes (P-4): a person sees and removes their own links. D-222 (#2349): the page links
  # one by signing in with GitHub, names the person first, and takes an attempt ehosctl started.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubAccounts, GitHubApp, GitHubAppMock}
  alias Ehos.DeploymentIdentities.GitHubLinkAttempt
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  @app %GitHubApp{client_id: "Iv23liTrial0001", client_secret: "the-app-secret-0001"}

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, grace: person_fixture()}
  end

  test "a person sees their link and removes it", c do
    link = link!(c.grace, "grace-gh")

    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

    assert has_element?(view, "#mine", "grace-gh")
    view |> element("#remove-#{link.id}") |> render_click()

    assert Repo.get!(GitHubAccount, link.id).removed_at
    assert has_element?(view, "#no-accounts")
  end

  test "another person's link is not theirs to remove", c do
    link = link!(c.administrator, "admin-gh")

    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")
    render_hook(view, "remove", %{"id" => link.id})

    assert has_element?(view, "#flash-error", "You cannot remove this GitHub account.")
    refute Repo.get!(GitHubAccount, link.id).removed_at
  end

  # #1094, D-223: anyone with the console reaches it from the row GitHub of Account › Profile.
  test "Account › Profile leads to it", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/people/settings")
    assert has_element?(view, "#github-accounts-link[href='/github-accounts']")
  end

  describe "linking an account (D-222)" do
    @describetag evidence: "D-222"

    test "names the person signed in, in the frame of their account, beside the button", c do
      mock_app()

      {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

      assert has_element?(view, "#object-header", c.grace.email)
      assert has_element?(view, "#object-tab-profile[aria-current='page']")
      assert has_element?(view, "#link-github-account", c.grace.email)

      assert has_element?(
               view,
               "#link-form[action='/github-accounts/link'][method='post'] button#link-button"
             )
    end

    test "without a GitHub App, says who turns it on and shows no button", c do
      stub(GitHubAppMock, :app, fn -> :none end)

      {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

      assert has_element?(view, "#no-github-app", "ehosctl upgrade --github-app")
      refute has_element?(view, "#link-form")
    end

    test "offers to continue an attempt that the person started with ehosctl", c do
      mock_app()
      conn = log_in_person(c.conn, c.grace)
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.grace), session: nil)

      {:ok, view, _html} = live(conn, ~p"/github-accounts?attempt=#{started.id}")

      assert has_element?(view, "#attempt", "ehosctl")
      assert has_element?(view, "#link-form input[name='attempt'][value='#{started.id}']")
      assert [%GitHubLinkAttempt{outcome: nil}] = attempts(c.grace)
    end

    # The form works before the page connects, so its first render already takes the attempt.
    test "continues the attempt from the page as first sent, before it connects", c do
      mock_app()
      conn = log_in_person(c.conn, c.grace)
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.grace), session: nil)

      html = conn |> get(~p"/github-accounts?attempt=#{started.id}") |> html_response(200)

      assert html
             |> LazyHTML.from_document()
             |> LazyHTML.query("#link-form input[name='attempt']")
             |> LazyHTML.attribute("value") == [started.id]
    end

    test "takes an attempt that is not an id for no attempt, and records nothing", c do
      mock_app()
      conn = log_in_person(c.conn, c.grace)

      for attempt <- ["", "not-an-id", "aaaaaaaaaaaaaaaa"] do
        {:ok, view, _html} = live(conn, ~p"/github-accounts?attempt=#{attempt}")

        refute has_element?(view, "#attempt-refused")
        refute has_element?(view, "#link-form input[name='attempt']")
      end

      assert Repo.all(from e in Event, where: e.action == "github_account.link") == []
    end

    test "refuses an attempt ehosctl started for another person, ends it, and records it once",
         c do
      mock_app()
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.administrator), session: nil)
      conn = log_in_person(c.conn, c.grace)

      {:ok, _view, _html} = live(conn, ~p"/github-accounts?attempt=#{started.id}")
      {:ok, view, _html} = live(conn, ~p"/github-accounts?attempt=#{started.id}")

      assert has_element?(view, "#attempt-refused", "does not belong")
      refute has_element?(view, "#link-form input[name='attempt']")
      assert Repo.get!(GitHubLinkAttempt, started.id).outcome == :not_yours

      assert Repo.all(
               from e in Event,
                 where: e.action == "github_account.link" and e.reason == "not_yours",
                 select: e.subject_id
             ) == [c.administrator.id]
    end

    test "shows how an attempt ended, and the advice to revoke the app on GitHub", c do
      mock_app()
      conn = log_in_person(c.conn, c.grace)
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.grace), session: nil)

      Repo.update_all(from(a in GitHubLinkAttempt, where: a.id == ^started.id),
        set: [
          outcome: :linked,
          revoke_failed: true,
          exchange_started_at: DateTime.utc_now(:second)
        ]
      )

      {:ok, view, _html} = live(conn, ~p"/github-accounts?attempt=#{started.id}")

      assert has_element?(view, "#attempt-linked")
      assert has_element?(view, "#attempt-advice", "Authorized GitHub Apps")
      refute has_element?(view, "#notices")
    end

    test "shows each notice not seen yet, once", c do
      mock_app()
      conn = log_in_person(c.conn, c.grace)
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.grace), session: nil)

      Repo.update_all(from(a in GitHubLinkAttempt, where: a.id == ^started.id),
        set: [outcome: :github_unavailable, revoke_failed: true]
      )

      {:ok, view, _html} = live(conn, ~p"/github-accounts")
      assert has_element?(view, "#notices", "Authorized GitHub Apps")

      {:ok, view, _html} = live(conn, ~p"/github-accounts")
      refute has_element?(view, "#notices")
    end

    test "pages the person's links, newest first", c do
      mock_app()
      now = DateTime.utc_now(:second)

      [oldest | _] =
        links = for n <- 1..51, do: link!(c.grace, "grace-#{n}", DateTime.add(now, n))

      newest = List.last(links)

      {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

      assert has_element?(view, "#remove-#{newest.id}")
      refute has_element?(view, "#remove-#{oldest.id}")

      view |> element("#older") |> render_click()

      assert has_element?(view, "#remove-#{newest.id}")
      assert has_element?(view, "#remove-#{oldest.id}")
      refute has_element?(view, "#older")
    end
  end

  defp link!(person, login, linked_at \\ DateTime.utc_now(:second)) do
    Repo.insert!(%GitHubAccount{
      person_id: person.id,
      github_id: System.unique_integer([:positive]),
      login: login,
      linked_at: linked_at,
      proof: :github_sign_in
    })
  end

  defp attempts(person),
    do: Repo.all(from a in GitHubLinkAttempt, where: a.person_id == ^person.id)

  defp mock_app, do: stub(GitHubAppMock, :app, fn -> @app end)
end
