defmodule EhosWeb.PeopleLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  @moduletag evidence: "D-31"

  test "someone who holds ehos.people.manage sees everyone, invited or joined", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    invited = unconfirmed_person_fixture()

    {:ok, view, _html} = conn |> log_in_person(administrator) |> live(~p"/people")

    assert has_element?(view, "#people-#{administrator.id}", "joined")
    assert has_element?(view, "#people-#{invited.id}", "invited")
  end

  test "someone without it is sent away and told which capability they lack", %{conn: conn} do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             conn |> log_in_person(operator) |> live(~p"/people")

    assert flash["error"] =~ "ehos.people.manage"
  end

  test "someone signed out is asked to sign in first", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/people")
  end
end
