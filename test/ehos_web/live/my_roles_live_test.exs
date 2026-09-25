defmodule EhosWeb.MyRolesLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents

  @moduletag evidence: "D-31"

  test "shows a person the roles bound to them, linked to their application", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging"})
    grace = person_fixture()

    binding =
      bind_role(grace, "taxvision.accountant", {:application, version.application_id, staging.id})

    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/me")

    assert has_element?(view, "#my-bindings-#{binding.id}", "taxvision in staging")
    assert has_element?(view, "#my-bindings-#{binding.id} a[href='/applications/taxvision']")
    refute has_element?(view, "#no-bindings")
  end

  test "someone with no roles is told so", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/me")

    assert has_element?(view, "#no-bindings")
  end

  test "creates an agent of one's own, and refuses the same name twice", %{conn: conn} do
    grace = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/me")

    view |> form("#agent-form", agent: %{name: "month-closer"}) |> render_submit()

    [agent] = Agents.list_agents(Scope.for_person(grace))
    assert agent.owner_id == grace.id
    assert has_element?(view, "#my-agents-#{agent.id}", "month-closer")

    html = view |> form("#agent-form", agent: %{name: "month-closer"}) |> render_submit()
    assert html =~ "you have one already"
  end

  test "someone signed out is asked to sign in first", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/me")
  end
end
