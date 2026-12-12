defmodule EhosWeb.DeploymentTrustsLiveTest do
  # D-110 (#530): an application's trusts of GitHub repositories in the console, through
  # Ehos.DeploymentIdentities as the API goes (P-4): its administrator trusts a repository, is
  # warned when the trust accepts pull requests or tags, and removes it; a deployer only sees them.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  @trust %{
    "repository" => "EmpoweredHouse/ledger",
    "repository_owner_id" => "101",
    "repository_id" => "2002",
    "refs" => "refs/pull/*/merge\nrefs/heads/main",
    "environments" => "",
    "workflow" => ""
  }

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    %{administrator: administrator, application: application}
  end

  defp path(application), do: ~p"/applications/#{application.name}/deployment-trusts"

  # D-222 (#2349): no run deploys until the installation has a GitHub App to link the accounts
  # that start them, so trusting a repository says so first.
  @tag evidence: "D-222"
  test "warns, beside the list and the form, when the installation has no GitHub App", c do
    Hammox.stub(Ehos.DeploymentIdentities.GitHubAppMock, :app, fn -> :none end)

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), path(c.application))
    assert has_element?(view, "#no-github-app", "ehosctl upgrade --github-app")

    render_patch(view, path(c.application) <> "?new")
    assert has_element?(view, "#no-github-app", "ehosctl upgrade --github-app")
  end

  @tag evidence: "D-222"
  test "does not warn when the installation has a GitHub App", c do
    Hammox.stub(Ehos.DeploymentIdentities.GitHubAppMock, :app, fn ->
      %Ehos.DeploymentIdentities.GitHubApp{client_id: "Iv23liTrial0001", client_secret: "s"}
    end)

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), path(c.application))
    refute has_element?(view, "#no-github-app")
  end

  test "an administrator trusts a repository, warned that it accepts pull requests", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), path(c.application))

    assert has_element?(view, "#no-trusts")
    assert has_element?(view, "#trusts-explained", "can deploy")

    # D-223: the form opens under the head of the list, which stays on the page.
    view |> element("#new-trust-button") |> render_click()
    assert has_element?(view, "#trusts #new-trust #trust-form")
    assert has_element?(view, "#no-trusts")
    refute has_element?(view, "#new-trust-button")
    refute has_element?(view, "#warning-pull-requests")

    view |> form("#trust-form", trust: @trust) |> render_change()
    assert has_element?(view, "#warning-pull-requests")
    refute has_element?(view, "#warning-tags")

    view |> form("#trust-form", trust: @trust) |> render_submit()

    assert_patch(view, path(c.application))
    assert [trust] = Repo.all(DeploymentIdentity)
    assert trust.refs == ["refs/pull/*/merge", "refs/heads/main"]
    assert trust.repository_id == 2002
    refute trust.ref_protected
    assert has_element?(view, "#trust-#{trust.id}")
    assert has_element?(view, "#trust-#{trust.id}-warning-pull_requests")
    refute has_element?(view, "#warning-pull-requests")

    # #1211: Stop trusting is the row's action, its label on one line.
    assert has_element?(
             view,
             "#trust-#{trust.id} > td:last-child #untrust-#{trust.id}.whitespace-nowrap"
           )

    view |> element("#untrust-#{trust.id}") |> render_click()
    assert Repo.get!(DeploymentIdentity, trust.id).removed_at
    assert has_element?(view, "#no-trusts")
  end

  test "tags without protected refs are warned of, and what does not fit is said", c do
    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), path(c.application) <> "?new")

    view
    |> form("#trust-form", trust: %{@trust | "refs" => "refs/tags/*"})
    |> render_change()

    assert has_element?(view, "#warning-tags")
    refute has_element?(view, "#warning-branches")

    # D-121: a branch beside pull requests, unprotected, is an unpinned way in for their authors.
    view
    |> form("#trust-form", trust: %{@trust | "refs" => "refs/pull/*/merge\nrefs/heads/main"})
    |> render_change()

    assert has_element?(view, "#warning-branches")

    html =
      view
      |> form("#trust-form", trust: %{@trust | "refs" => "main", "repository_id" => "0"})
      |> render_submit()

    assert html =~ "is not a ref"
    assert Repo.aggregate(DeploymentIdentity, :count) == 0
  end

  test "a deployer sees the trusts but cannot set or remove one", c do
    {:ok, trust} =
      DeploymentIdentities.trust(Scope.for_person(c.administrator), c.application.name, %{
        @trust
        | "refs" => ["refs/heads/main"]
      })

    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator", {:application, c.application.id})

    {:ok, view, _html} = live(log_in_person(c.conn, deployer), path(c.application))

    assert has_element?(view, "#trust-#{trust.id}")
    refute has_element?(view, "#untrust-#{trust.id}")
    refute has_element?(view, "#new-trust-button")

    # The form's address takes them to the list's (#688).
    to = path(c.application)

    assert {:error, {:live_redirect, %{to: ^to}}} =
             live(log_in_person(c.conn, deployer), to <> "?new")
  end

  # D-39: an event for the list, sent while the form stands in its place, is answered.
  test "a removal sent while the form is open is answered", c do
    {:ok, trust} =
      DeploymentIdentities.trust(Scope.for_person(c.administrator), c.application.name, %{
        @trust
        | "refs" => ["refs/heads/main"]
      })

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), path(c.application) <> "?new")

    render_click(view, "untrust", %{"id" => trust.id})

    assert has_element?(view, "#flash-info", "You stopped trusting")
    assert has_element?(view, "#trust-form")
  end

  # #699: the form goes once the right to set a trust is gone, so it is not refused again and again.
  test "the form goes back to the list once setting a trust is refused", c do
    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), path(c.application) <> "?new")

    Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.administrator, "ehos.platform_operator")

    view |> form("#trust-form", trust: @trust) |> render_submit()

    assert_patch(view, path(c.application))
    assert has_element?(view, "#flash-error", "You cannot trust a repository")
    refute has_element?(view, "#trust-form")
    refute has_element?(view, "#new-trust-button")
    assert Repo.all(DeploymentIdentity) == []
  end

  # #708: the form opens by the right held when it is opened, not when the list was last shown.
  test "the form does not open once the right to set a trust is lost meanwhile", c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), path(c.application))
    assert has_element?(view, "#new-trust-button")

    Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.administrator, "ehos.platform_operator")

    render_patch(view, path(c.application) <> "?new")

    assert_patch(view, path(c.application))
    assert has_element?(view, "#trusts")
    refute has_element?(view, "#trust-form")
    refute has_element?(view, "#new-trust-button")
  end

  test "the form opens once the right to set a trust is gained meanwhile", c do
    person = person_fixture()
    bind_role(person, "ehos.platform_operator", {:application, c.application.id})

    {:ok, view, _html} = live(log_in_person(c.conn, person), path(c.application))
    refute has_element?(view, "#new-trust-button")

    bind_role(person, "ehos.administrator")

    render_patch(view, path(c.application) <> "?new")

    assert has_element?(view, "#trust-form")
  end

  # The list is not rendered while the form is open, so what was streamed to it then is gone.
  test "lists the trusts again when the form is left", c do
    {:ok, trust} =
      DeploymentIdentities.trust(Scope.for_person(c.administrator), c.application.name, %{
        @trust
        | "refs" => ["refs/heads/main"]
      })

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), path(c.application) <> "?new")

    view |> element("#back-to-trusts") |> render_click()

    assert_patch(view, path(c.application))
    assert has_element?(view, "#trust-#{trust.id}")
  end

  test "someone who may deploy in one environment only sees no list, and nothing is recorded",
       c do
    environment = environment_fixture(%{type: "production"})
    deployer = person_fixture()

    bind_role(
      deployer,
      "ehos.platform_operator",
      {:application, c.application.id, environment.id}
    )

    {:ok, view, _html} = live(log_in_person(c.conn, deployer), path(c.application))

    assert has_element?(view, "#trusts-unseen")
    refute has_element?(view, "#trusts")

    refute Repo.exists?(from e in Ehos.Audit.Event, where: e.action == "deployment_identity.read")
  end

  test "the application's page links to it for whoever may see the trusts", c do
    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), ~p"/applications/#{c.application.name}")

    assert has_element?(view, "#object-tab-settings[href='#{path(c.application)}']")
  end
end
