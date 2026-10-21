defmodule EhosWeb.ConsoleAccessTest do
  # D-131: opening the console needs ehos.console.use, which ehos.member and every other EHOS
  # capability give; someone without it gets a bare page with their applications and settings.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-131"

  @console_pages ~w(/me /me/activity /credentials /ehos-yaml /environments /bindings)

  test "someone without the console is sent home from every console page, each refusal recorded",
       %{conn: conn} do
    person = person_fixture()
    conn = log_in_person(conn, person, member: false)

    for path <- @console_pages do
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, path)
    end

    refusals =
      Repo.all(
        from e in Event,
          where: e.action == "page.open" and e.outcome == :refused and e.actor_id == ^person.id
      )

    assert length(refusals) == length(@console_pages)
    assert Enum.all?(refusals, &(&1.capability == "ehos.console.use"))
  end

  test "home is a bare page with their applications and their settings", %{conn: conn} do
    page =
      conn |> log_in_person(person_fixture(), member: false) |> get(~p"/") |> html_response(200)

    document = LazyHTML.from_document(page)

    refute document |> LazyHTML.query("#navigation") |> Enum.any?()
    assert document |> LazyHTML.query("#no-console #no-applications") |> Enum.any?()

    assert document |> LazyHTML.query("#account-settings") |> LazyHTML.attribute("href") ==
             ["/people/settings"]

    refute page =~ "ehos.console.use"
  end

  test "their settings stay theirs", %{conn: conn} do
    {:ok, view, _html} =
      conn |> log_in_person(person_fixture(), member: false) |> live(~p"/people/settings")

    refute has_element?(view, "#navigation")
  end

  test "any EHOS role opens the console without ehos.member", %{conn: conn} do
    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")

    assert {:ok, _view, _html} = conn |> log_in_person(reader, member: false) |> live(~p"/me")
  end

  test "ehos.member opens the console, and only one's own access", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/me")

    assert has_element?(view, "#nav-my-roles")
    refute has_element?(view, "#nav-environments")
  end
end
