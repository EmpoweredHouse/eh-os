defmodule EhosWeb.NavigationTest do
  # The menu has 4 links, each shown when its page lets the reader in (D-223); the account box
  # holds the account's tabs and Sign out.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import EhosWeb.PlainPage
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  @moduletag evidence: "D-31"

  defp settings(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/account/profile")
    view
  end

  defp administrator do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    administrator
  end

  describe "the menu" do
    @tag evidence: "D-223"
    test "an administrator is shown Home, Applications, People and Installation, in that order",
         %{conn: conn} do
      view = settings(conn, administrator())

      assert menu(view) == ~w(nav-home nav-applications nav-people nav-installation)
      assert has_element?(view, ~s(#nav-installation[href="/installation"]))
    end

    @tag evidence: "D-223"
    test "someone who holds no role is shown Home alone", %{conn: conn} do
      view = settings(conn, person_fixture())

      assert menu(view) == ~w(nav-home)
    end

    @tag evidence: "D-82"
    test "a people reader is shown People and no Installation", %{conn: conn} do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      view = settings(conn, reader)

      assert menu(view) == ~w(nav-home nav-people)
    end

    @tag evidence: "D-82"
    test "an application's role sees no Installation, and its pages refuse them", %{conn: conn} do
      version = submit_manifest!(administrator())
      environment = environment_fixture()
      user = person_fixture()
      bind_role(user, "office.accountant", {:application, version.application_id, environment.id})

      view = settings(conn, user)

      refute has_element?(view, "#nav-installation")

      for path <- [
            ~p"/installation/environments",
            ~p"/installation/resources",
            ~p"/installation",
            ~p"/installation/audit"
          ] do
        assert {:error, {:redirect, %{to: "/"}}} = conn |> log_in_person(user) |> live(path)
      end
    end

    @tag evidence: "D-82"
    test "a platform capability at any scope shows Installation", %{conn: conn} do
      view = settings(conn, platform_viewer_fixture())

      assert has_element?(view, ~s(#nav-installation[href="/installation"]))
    end

    @tag evidence: "D-223"
    test "the installation's tabs are on its pages, and the menu has no More", %{conn: conn} do
      view = settings(conn, administrator())

      assert more(view) == []
      refute has_element?(view, "#navigation [data-group=more]")
    end

    # D-223: the role bindings are under the tab Access of an application, which the menu does
    # not hold.
    @tag evidence: "D-82"
    test "someone who manages role bindings in one environment finds them on the application",
         %{conn: conn} do
      application_id = submit_manifest!(administrator()).application_id
      staging_admin = person_fixture()

      bind_role(
        staging_admin,
        "ehos.application_administrator",
        {:application, application_id, environment_fixture().id}
      )

      view = settings(conn, staging_admin)
      refute "nav-bindings" in more(view)
      refute "nav-applications" in menu(view)

      {:ok, view, _html} = conn |> log_in_person(staging_admin) |> live(~p"/applications/office")
      assert has_element?(view, "#object-tab-access")
    end

    test "on a phone the menu opens under one button", %{conn: conn} do
      view = settings(conn, administrator())

      assert has_element?(view, ~s(#menu-toggle[aria-controls="menu"]))
      assert has_element?(view, "#menu #navigation")
      assert has_element?(view, "#menu #account")
    end

    test "every link leads to a page that lets its viewer in", %{conn: conn} do
      administrator = administrator()
      conn = log_in_person(conn, administrator)
      mock_environment_statuses({:ok, %{}})
      Ehos.InstallationCluster.mock_list(%{})
      Ehos.LogStore.stub_log_store([])

      {[home], pages} =
        administrator
        |> EhosWeb.Navigation.links()
        |> Enum.filter(&(&1.group in [:main, :more]))
        |> Enum.split_with(&(&1.to == "/"))

      assert conn |> get(home.to) |> html_response(200)

      for link <- pages do
        assert {:ok, _view, _html} = live(conn, link.to)
      end
    end
  end

  describe "the link of the page being viewed" do
    @tag evidence: "D-42"
    test "is the link of the object the page belongs to" do
      administrator = administrator()
      Ehos.Authority.bind_member(administrator)
      links = EhosWeb.Navigation.links(administrator)

      active = fn path ->
        for link <- EhosWeb.Navigation.mark_active(links, path), link.active?, do: link.id
      end

      assert active.("/") == ["nav-home"]
      assert active.("/applications/office") == ["nav-applications"]
      assert active.("/applications/office/logs") == ["nav-applications"]
      assert active.("/applicationsx") == []
      assert active.("/people") == ["nav-people"]
      assert active.("/installation") == ["nav-installation"]
      assert active.("/installation/domains") == ["nav-installation"]
      assert active.("/installation/audit") == ["nav-installation"]
      assert active.("/installation/environments/staging") == ["nav-installation"]
      assert active.("/installation/resources/pg-1") == ["nav-installation"]
      assert active.("/installation/logs") == ["nav-installation"]
      assert active.("/account/credentials") == ["account-credentials"]
      assert active.("/account/roles") == ["account-roles"]
      assert active.("/account/activity") == ["account-activity"]
      assert active.("/account/profile") == ["account-profile"]
      assert active.("/account/profile/github") == ["account-profile"]
      assert active.("/account/profile/theme") == ["account-profile"]
      # D-230: Sign-ins has an address of its own, so it, not Profile, owns its page (#2370).
      assert active.("/account/sign-ins") == ["account-sign-ins"]
    end

    @tag evidence: "D-42"
    test "is marked on the page", %{conn: conn} do
      {:ok, view, _html} = conn |> log_in_person(administrator()) |> live(~p"/people")

      assert has_element?(view, "#nav-people[aria-current=page]")
      refute has_element?(view, "#nav-home[aria-current]")
    end

    @tag evidence: "D-42"
    test "is marked in the account box on a page of the account", %{conn: conn} do
      {:ok, view, _html} =
        conn |> log_in_person(person_fixture()) |> live(~p"/account/credentials")

      assert ids(view, "#account [aria-current=page]") == ["account-open"]
      refute has_element?(view, "#navigation [aria-current]")
    end

    @tag evidence: "D-42"
    test "is marked in the account box on the pages of several tabs of the account, and not on People",
         %{conn: conn} do
      conn = log_in_person(conn, administrator())

      for path <-
            ~w(/account/roles /account/profile /account/profile/theme /account/activity) do
        {:ok, view, _html} = live(conn, path)
        assert ids(view, "#account [aria-current=page]") == ["account-open"], path
      end

      {:ok, view, _html} = live(conn, ~p"/people")
      assert ids(view, "#account [aria-current=page]") == []
    end
  end

  describe "the account box" do
    test "says who is signed in, and its menu opens the account and holds Sign out",
         %{conn: conn} do
      person = person_fixture()

      view = settings(conn, person)

      assert has_element?(view, "#signed-in-as", person.email)

      # The account shows its tabs itself; the menu does not repeat them.
      assert account_menu(view) == ~w(account-open log-out)
      assert has_element?(view, ~s(#account-open[href="/account/roles"]), "Account")
      assert has_element?(view, ~s(#account #log-out[data-method="delete"]))
    end

    @tag evidence: "D-131"
    test "someone who may not open the console finds only the settings of their account",
         %{conn: conn} do
      view =
        conn
        |> log_in_person(person_fixture(), member: false)
        |> open_page(~p"/people/reauthenticate")

      refute on_page?(view, "#navigation")
      assert account_menu(view) == ~w(account-open log-out)
      assert on_page?(view, ~s(#account-open[href="/account/profile"]))
      assert on_page?(view, "#account #log-out")
    end

    @tag evidence: "D-42"
    test "someone a console page asks to re-authenticate keeps their menu", %{conn: conn} do
      view =
        conn |> log_in_person(person_fixture()) |> open_page(~p"/people/reauthenticate")

      assert on_page?(view, "#nav-home")
      assert on_page?(view, "#account #account-open")
    end
  end

  # #832: whoever logs in may be someone else than whoever the browser is signed in as.
  test "someone signed in is shown no menu on the log-in page", %{conn: conn} do
    view = conn |> log_in_person(person_fixture()) |> open_page(~p"/people/log-in")

    refute on_page?(view, "#navigation")
    refute on_page?(view, "#sidebar")
  end

  test "someone signed out is shown no menu on the log-in page", %{conn: conn} do
    view = open_page(conn, ~p"/people/log-in")

    refute on_page?(view, "#navigation")
    refute on_page?(view, "#sidebar")
  end

  defp menu(view), do: ids(view, "#navigation [data-group=main] a")

  defp more(view), do: ids(view, "#navigation [data-group=more] a")

  defp account_menu(view), do: ids(view, "#account a")

  defp ids(view, selector) do
    view
    |> html()
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute("id")
  end

  defp html(%EhosWeb.PlainPage{html: html}), do: html
  defp html(view), do: render(view)

  defp mock_environment_statuses(statuses),
    do: Hammox.stub(Ehos.Environments.ClusterMock, :environment_statuses, fn -> statuses end)
end
