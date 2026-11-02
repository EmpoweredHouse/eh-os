defmodule EhosWeb.UnknownPathControllerTest do
  # #1147: a path EHOS's API does not have is refused as the API refuses, for a caller with a
  # credential, and refused 401 as on every route for a caller without one.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  defp as(conn, person) do
    Ehos.Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "refuses a path under /api/v1 as not_found, naming the method and the path", %{conn: conn} do
    conn = conn |> as(person_fixture()) |> post("/api/v1/applications/office/no-such-thing", %{})

    assert %{"error" => "not_found", "message" => message} = json_response(conn, 404)
    assert message =~ "POST /api/v1/applications/office/no-such-thing"
  end

  test "refuses any method, and a path one segment deep", %{conn: conn} do
    for method <- [:get, :put, :patch, :delete] do
      conn =
        build_conn() |> as(person_fixture()) |> dispatch(@endpoint, method, "/api/v1/nothing")

      assert %{"error" => "not_found"} = json_response(conn, 404)
    end

    assert %{"error" => "not_found"} =
             conn |> as(person_fixture()) |> post("/api/v1") |> json_response(404)
  end

  test "refuses a path under the old prefix the same way, and says it is deprecated", %{
    conn: conn
  } do
    conn = conn |> as(person_fixture()) |> get("/api/nothing")

    assert %{"error" => "not_found"} = json_response(conn, 404)
    assert get_resp_header(conn, "deprecation") == ["@1791676800"]
  end

  test "refuses a caller without a credential 401, as a route that exists does", %{conn: conn} do
    unknown = get(conn, "/api/v1/nothing")
    known = get(build_conn(), "/api/v1/installation")

    assert json_response(unknown, 401) == json_response(known, 401)
  end

  test "leaves the routes of the API to answer as before", %{conn: conn} do
    assert conn |> as(person_fixture()) |> get(~p"/api/v1/me/roles") |> json_response(200)
  end
end
