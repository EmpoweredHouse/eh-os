defmodule EhosWeb.LicenseLiveTest do
  # D-212 (#2589) in the console: the installation's identifier and state, the license in force,
  # and a license installed from a file, refused or not.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Licensing
  alias Ehos.Licensing.ReleaseMock

  @moduletag :capture_log
  @moduletag evidence: "D-212"

  setup :verify_on_exit!

  setup %{conn: conn} do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> ["sso"] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    %{
      conn: log_in_person(conn, administrator),
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now())
    }
  end

  test "a new installation shows its identifier and that it is unregistered", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-identifier", c.sub)
    assert has_element?(view, "#license-state", "Unregistered")
    assert has_element?(view, "#no-licenses")
  end

  test "installs an EE license from a file and shows it in force", c do
    claims = ee_claims(c.sub, c.now, features: ["sso"])
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    upload(view, sign(c.key, claims) <> "\n")
    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-info", "You installed the Enterprise license for Kestrow.")
    assert has_element?(view, "#license-state", "Enterprise")
    assert has_element?(view, "#license-features", "sso")
    assert has_element?(view, "#license-report", "Every 7 days")
    assert has_element?(view, "#license-#{claims["jti"]}", "In force")
  end

  test "says why a license for another installation is refused, and keeps nothing", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    upload(view, sign(c.key, claims("another-installation", c.now)))
    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-error", "The license is for another installation.")
    assert has_element?(view, "#no-licenses")
  end

  test "asks for a file when none is chosen", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-error", "Choose a license file")
  end

  test "a person without ehos.license.manage cannot open the page", %{conn: conn} do
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_person(person) |> live(~p"/installation/license")
  end

  defp upload(view, token) do
    file =
      file_input(view, "#install-license-form", :license, [
        %{name: "license.jwt", content: token, type: "application/jwt"}
      ])

    render_upload(file, "license.jwt")
  end
end
