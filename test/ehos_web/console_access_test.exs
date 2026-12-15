defmodule EhosWeb.ConsoleAccessTest do
  # D-131: opening the console needs ehos.console.use, which ehos.member and every other EHOS
  # capability give; someone without it gets a bare page with their applications and settings.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.Repo

  @moduletag evidence: "D-131"

  # Every page of the console's live session, a parameter given any value: the console's check
  # comes before anything the page looks up.
  @console_pages (for route <- EhosWeb.Router.__routes__(),
                      {_view, _action, _opts, %{name: :require_authenticated_person}} <-
                        [route.metadata[:phoenix_live_view]] do
                    route.path
                    |> String.split("/")
                    |> Enum.map_join("/", &String.replace(&1, ~r/^:.*/, "x"))
                  end)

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

  test "every console page is in the console's session" do
    assert length(@console_pages) > 25
    assert "/account/profile" not in @console_pages
  end

  test "EHOS's API refuses their credential, recorded", %{conn: conn} do
    person = person_fixture()
    {:bound, binding} = Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    Repo.delete!(binding)

    body =
      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> get(~p"/api/v1/me/roles")
      |> json_response(403)

    assert body["error"] == "no_console"

    assert [_] =
             Repo.all(
               from e in Event,
                 where:
                   e.action == "api.call" and e.reason == "missing_capability" and
                     e.subject_id == ^person.id
             )
  end

  test "a Credentials page left open since issues nothing once the console is closed",
       %{conn: conn} do
    person = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/account/credentials")

    Repo.delete_all(
      from b in Ehos.Authority.RoleBinding,
        where: b.principal_id == ^person.id and b.role == "ehos.member"
    )

    html = view |> form("#credential-form", credential: %{audience: "ehos"}) |> render_submit()

    assert html =~ "no longer has access to EHOS itself"
    refute has_element?(view, "#issued-token")
  end

  test "a credential of theirs refused again and again is recorded at most 60 times a minute",
       %{conn: conn} do
    person = person_fixture()
    {:bound, binding} = Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    Repo.delete!(binding)

    for _call <- 1..61 do
      assert conn
             |> put_req_header("authorization", "Bearer #{token}")
             |> get(~p"/api/v1/me/roles")
             |> json_response(403)
    end

    assert 60 ==
             Repo.aggregate(
               from(e in Event, where: e.action == "api.call" and e.subject_id == ^person.id),
               :count
             )
  end

  test "the console issues no credential for EHOS's API to them" do
    person = person_fixture()

    assert {:error, _refused} =
             Credentials.issue(Scope.for_person(person), :ehos)
  end

  test "home is a bare page with their applications and their settings", %{conn: conn} do
    page =
      conn |> log_in_person(person_fixture(), member: false) |> get(~p"/") |> html_response(200)

    document = LazyHTML.from_document(page)

    refute document |> LazyHTML.query("#navigation") |> Enum.any?()
    refute document |> LazyHTML.query("#sidebar") |> Enum.any?()
    assert document |> LazyHTML.query("#no-console #log-out") |> Enum.any?()
    assert document |> LazyHTML.query("#no-console #no-applications") |> Enum.any?()

    assert document |> LazyHTML.query("#account-settings") |> LazyHTML.attribute("href") ==
             ["/account/profile"]

    refute page =~ "ehos.console.use"
  end

  test "their settings stay theirs", %{conn: conn} do
    {:ok, view, _html} =
      conn |> log_in_person(person_fixture(), member: false) |> live(~p"/account/profile")

    refute has_element?(view, "#sidebar")
    assert has_element?(view, "#your-applications")
  end

  test "any EHOS role opens the console without ehos.member", %{conn: conn} do
    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")

    assert {:ok, _view, _html} =
             conn |> log_in_person(reader, member: false) |> live(~p"/account/roles")
  end

  test "ehos.member opens the console, and only one's own access", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/account/roles")

    assert has_element?(view, ~s(#account #account-open[href="/account/roles"]))
    refute has_element?(view, "#nav-installation")
  end
end
