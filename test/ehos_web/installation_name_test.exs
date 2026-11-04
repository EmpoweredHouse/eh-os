defmodule EhosWeb.InstallationNameTest do
  # A person with several installations open tells their consoles apart by the installation's
  # name, in the console's corner and in the browser tab's title. Swaps the installation's
  # description, which every other test reads.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  alias Ehos.Installation

  setup do
    installation = Application.get_env(:ehos, Installation, [])
    on_exit(fn -> Application.put_env(:ehos, Installation, installation) end)
  end

  test "an installation is named by its installer's name, else by its console's host" do
    Application.put_env(:ehos, Installation, description: %{name: "office"})
    assert Installation.display_name() == "office"

    Application.put_env(:ehos, Installation, [])
    assert Installation.display_name() == "ehos.test"

    # An address with no host, which no release has, is shown as it is rather than as nothing.
    credentials = Application.fetch_env!(:ehos, Ehos.Credentials)
    on_exit(fn -> Application.put_env(:ehos, Ehos.Credentials, credentials) end)
    Application.put_env(:ehos, Ehos.Credentials, Keyword.put(credentials, :issuer, "ehos"))
    assert Installation.display_name() == "ehos"
  end

  test "the log-in page names the installation in its corner and in its title", %{conn: conn} do
    Application.put_env(:ehos, Installation, description: %{name: "office"})

    {:ok, view, html} = live(conn, ~p"/people/log-in")

    assert has_element?(view, "#lockup #installation-name", "office")
    assert has_element?(view, "#sign-in-title", "Sign in to")
    assert has_element?(view, "#sign-in-title span", "office")
    assert page_title(view) == "office · Console · EHOS"

    assert html |> LazyHTML.from_document() |> LazyHTML.query("title") |> LazyHTML.text() =~
             "office · "
  end

  test "the console names the installation beside its pages, by host when it has no name",
       %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/me")

    assert has_element?(view, "#sidebar #installation-name", "ehos.test")
    assert page_title(view) == "ehos.test · My roles · EHOS"
  end

  test "the sign-in discovery names the installation for ehosctl, only when the chart does",
       %{conn: conn} do
    Application.put_env(:ehos, Installation, description: %{name: "office"})

    discovery = conn |> get("/.well-known/openid-configuration") |> json_response(200)
    assert discovery["ehos_installation_name"] == "office"

    Application.put_env(:ehos, Installation, [])

    discovery = build_conn() |> get("/.well-known/openid-configuration") |> json_response(200)
    refute Map.has_key?(discovery, "ehos_installation_name")
  end
end
