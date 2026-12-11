defmodule EhosWeb.SystemSettingsLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  test "the account menu leads to the account's profile and to the theme's page, not the theme",
       %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/credentials")

    assert has_element?(view, ~s|#account #account-profile[href="/people/settings"]|)
    assert has_element?(view, ~s|#account #account-system-settings[href="/system/settings"]|)
    refute has_element?(view, "#theme-toggle")
  end

  test "offers the three themes, in the page and nowhere else", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/system/settings")

    for theme <- ~w(system light dark) do
      assert has_element?(view, "#theme #theme-toggle [data-phx-theme=#{theme}]")
    end

    refute has_element?(view, "header #theme-toggle")
    refute has_element?(view, "#account #theme-toggle")
  end

  # D-131: like the account's settings, bare for someone who may not open the console, and without
  # the top bar's theme beside the page's.
  test "someone without the console gets it bare, with the theme once", %{conn: conn} do
    {:ok, view, _html} =
      conn |> log_in_person(person_fixture(), member: false) |> live(~p"/system/settings")

    refute has_element?(view, "#sidebar")
    assert has_element?(view, "#theme #theme-toggle")
    refute has_element?(view, "header #theme-toggle")
    assert has_element?(view, ~s|#your-applications[href="/"]|)
    assert has_element?(view, "#log-out")
  end

  test "someone signed out is sent to log in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/system/settings")
  end
end
