defmodule EhosWeb.PageControllerTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  test "GET / serves the EHOS home page", %{conn: conn} do
    conn = get(conn, ~p"/")

    assert html_response(conn, 200) =~ "Software your company owns"
  end

  test "GET / forbids scripts and frames from any other origin", %{conn: conn} do
    conn = get(conn, ~p"/")

    [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "default-src 'self'"
    assert policy =~ "frame-ancestors 'none'"
    refute policy =~ "unsafe-inline"
  end

  test "GET / offers someone signed out only to log in", %{conn: conn} do
    document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(document, "#log-in") |> Enum.count() == 1
    assert LazyHTML.query(document, "#navigation") |> Enum.empty?()
  end

  @tag evidence: "D-31"
  test "GET / shows someone signed in the pages they may open, and only those", %{conn: conn} do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator")

    document =
      conn
      |> log_in_person(registrar)
      |> get(~p"/")
      |> html_response(200)
      |> LazyHTML.from_document()

    assert LazyHTML.query(document, "#nav-applications") |> Enum.count() == 1
    assert LazyHTML.query(document, "#nav-people") |> Enum.empty?()
    assert LazyHTML.query(document, "#log-out") |> Enum.count() == 1
  end
end
