defmodule EhosWeb.GitHubAccountsLiveTest do
  # D-110 (#530): GitHub accounts in the console, through Ehos.DeploymentIdentities.GitHubAccounts
  # as the API goes (P-4): a person sees and removes their own links. D-222 ended claims, so a
  # page loaded before that sends one is refused.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, grace: person_fixture()}
  end

  test "a person sees their link and removes it", c do
    link =
      Repo.insert!(%GitHubAccount{
        person_id: c.grace.id,
        github_id: System.unique_integer([:positive]),
        login: "grace-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :run_claim
      })

    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")

    assert has_element?(view, "#mine", "grace-gh")
    refute has_element?(view, "#waiting")
    view |> element("#remove-#{link.id}") |> render_click()

    assert Repo.get!(GitHubAccount, link.id).removed_at
    assert has_element?(view, "#no-accounts")
  end

  @tag evidence: "D-222"
  test "a claim or a confirmation from a page loaded before is refused, saying how a link is made",
       c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/github-accounts")

    for {event, params} <- [
          {"claim", %{"exchange" => Ecto.UUID.generate()}},
          {"confirm", %{"id" => Ecto.UUID.generate(), "github_id" => "1"}}
        ] do
      render_hook(view, event, params)
      assert has_element?(view, "#flash-error", "A person links their own account by signing in")
    end

    assert Repo.all(GitHubAccount) == []

    {:ok, people, _html} = live(log_in_person(build_conn(), c.administrator), ~p"/people")
    refute has_element?(people, "#github-claims")
  end

  test "another person's link is not theirs to remove", c do
    link =
      Repo.insert!(%GitHubAccount{
        person_id: c.administrator.id,
        github_id: System.unique_integer([:positive]),
        login: "admin-gh",
        linked_at: DateTime.utc_now(:second),
        proof: :run_claim
      })

    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/github-accounts")
    render_hook(view, "remove", %{"id" => link.id})

    assert has_element?(view, "#flash-error", "You cannot remove this GitHub account.")
    refute Repo.get!(GitHubAccount, link.id).removed_at
  end

  # #1094: anyone signed in reaches it from the menu.
  test "the menu leads to it", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.grace), ~p"/me")
    assert has_element?(view, "#nav-github-accounts[href='/github-accounts']")
  end
end
