defmodule EhosWeb.MyRolesLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents

  @moduletag evidence: "D-31"

  test "shows a person the roles bound to them, where they hold", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging"})
    grace = person_fixture()

    binding =
      bind_role(grace, "taxvision.accountant", {:application, version.application_id, staging.id})

    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/me")

    assert has_element?(view, "#my-bindings-#{binding.id}", "taxvision in staging")
    # An application's role does not open the application's page, so it is not linked.
    refute has_element?(view, "#my-bindings-#{binding.id} a")
    refute has_element?(view, "#no-bindings")
  end

  test "links a binding to its application when the viewer may open its page", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging"})
    linus = person_fixture()

    binding =
      bind_role(
        linus,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

    {:ok, view, _html} = conn |> log_in_person(linus) |> live(~p"/me")

    assert has_element?(view, "#my-bindings-#{binding.id} a[href='/applications/taxvision']")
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

  # D-39: a crafted event can send anything as the name, or none; it is refused as a name, not as
  # someone signed out.
  @tag evidence: "D-39"
  test "refuses, and records, a name that is not a string", %{conn: conn} do
    grace = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/me")

    for params <- [%{"agent" => %{"name" => ["x"]}}, %{"agent" => "x"}, %{}] do
      render_submit(view, "create_agent", params)
      refute has_element?(view, "#flash-error", "Sign in")
    end

    rows = Ehos.Repo.all_by(Ehos.Audit.Event, action: "agent.create", actor_id: grace.id)
    assert length(rows) == 3
    assert Enum.all?(rows, &({&1.outcome, &1.reason} == {:refused, "invalid"}))
  end

  test "someone signed out is asked to sign in first", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/me")
  end
end
