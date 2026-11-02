defmodule EhosWeb.UnknownPathControllerTest do
  # #1147: a path EHOS's API does not have is refused as the API refuses, no_route, for a caller
  # with a credential, and refused 401 as on every route for a caller without one.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  defp as(conn, person) do
    Ehos.Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  defp refusal(method, path) do
    %{
      "error" => "no_route",
      "message" =>
        "EHOS's API has no route #{method} #{path}. GET /api/v1 lists the routes that it has."
    }
  end

  test "refuses a path under /api/v1 as no_route, naming the method and the path", %{conn: conn} do
    path = "/api/v1/applications/office/no-such-thing"
    conn = conn |> as(person_fixture()) |> post(path, %{})

    assert json_response(conn, 404) == refusal("POST", path)
  end

  test "refuses any method, and the API's own path with a method it does not have" do
    for method <- [:get, :put, :patch, :delete] do
      conn =
        build_conn() |> as(person_fixture()) |> dispatch(@endpoint, method, "/api/v1/nothing")

      expected = refusal(method |> Atom.to_string() |> String.upcase(), "/api/v1/nothing")
      assert json_response(conn, 404) == expected
    end

    conn = build_conn() |> as(person_fixture()) |> post("/api/v1")
    assert json_response(conn, 404) == refusal("POST", "/api/v1")
  end

  test "answers JSON to a call that accepts only HTML", %{conn: conn} do
    conn =
      conn
      |> as(person_fixture())
      |> put_req_header("accept", "text/html")
      |> get("/api/v1/nothing")

    assert json_response(conn, 404) == refusal("GET", "/api/v1/nothing")
  end

  test "refuses a path under the old prefix the same way, and does not call it deprecated", %{
    conn: conn
  } do
    conn = conn |> as(person_fixture()) |> get("/api/nothing")

    assert json_response(conn, 404) == refusal("GET", "/api/nothing")
    assert get_resp_header(conn, "deprecation") == []
  end

  test "refuses a caller without a credential 401, as a route that exists does", %{conn: conn} do
    unknown = get(conn, "/api/v1/nothing")
    known = get(build_conn(), "/api/v1/installation")

    assert {unknown.status, json_response(unknown, 401)} ==
             {known.status, json_response(known, 401)}

    assert get_resp_header(unknown, "www-authenticate") ==
             get_resp_header(known, "www-authenticate")
  end

  test "leaves the routes of the API to answer as before", %{conn: conn} do
    assert conn |> as(person_fixture()) |> get(~p"/api/v1/me/roles") |> json_response(200)
  end

  test "tells its two routes from the routes of the API" do
    last =
      Enum.filter(Phoenix.Router.routes(EhosWeb.Router), &EhosWeb.UnknownPathController.route?/1)

    assert Enum.map(last, &{&1.verb, &1.path}) == [{:*, "/api/v1/*path"}, {:*, "/api/*path"}]
  end
end
