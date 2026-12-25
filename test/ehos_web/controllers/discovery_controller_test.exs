defmodule EhosWeb.DiscoveryControllerTest do
  # D-91: `GET /api/v1` says what this EHOS is and what it works with, to any credential for its
  # API, and the routes it lists are the router's.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  @moduletag evidence: "D-91"

  defp as(conn, scope) do
    # D-131: EHOS's API is for someone let in, as an invitation lets them in.
    Ehos.Authority.bind_member(scope.person)
    {:ok, %{token: token}} = Credentials.issue(scope, :ehos)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "describes this EHOS to a person who holds no role", %{conn: conn} do
    body =
      conn |> as(Scope.for_person(person_fixture())) |> get(~p"/api/v1") |> json_response(200)

    assert Map.delete(body, "routes") == Ehos.Version.describe()
    assert body["produces"] == ["ehos.api/v1", "ehos.bus/v1", "ehos.credential/v1"]
    assert body["requires"] == %{"ehosctl" => ">= 0.3.0"}
  end

  test "refuses a call without a credential", %{conn: conn} do
    assert conn |> get(~p"/api/v1") |> json_response(401)
  end

  test "lists every route of /api/v1, from the router, and none of the old paths", %{conn: conn} do
    %{"routes" => routes} =
      conn |> as(Scope.for_person(person_fixture())) |> get(~p"/api/v1") |> json_response(200)

    assert %{"method" => "GET", "path" => "/api/v1/installation"} in routes
    assert %{"method" => "POST", "path" => "/api/v1/deployments"} in routes
    assert %{"method" => "PATCH", "path" => "/api/v1/people/:id"} in routes
    assert Enum.all?(routes, &String.starts_with?(&1["path"], "/api/v1/"))
    assert routes == Enum.uniq(routes)

    v1 =
      for route <- Phoenix.Router.routes(EhosWeb.Router),
          String.starts_with?(route.path, "/api/v1/"),
          not EhosWeb.UnknownPathController.route?(route),
          uniq: true,
          do: %{
            "method" => route.verb |> Atom.to_string() |> String.upcase(),
            "path" => route.path
          }

    assert Enum.sort(routes) == Enum.sort(v1)
  end

  # Routes added after 0.5, which never had an old path to keep.
  @v1_only [{:post, "/api/v1/mail"}, {:post, "/api/v1/people/capability-checks"}]

  test "every route of /api/v1 still answers at its old path, through 0.5" do
    old =
      for route <- Phoenix.Router.routes(EhosWeb.Router),
          String.starts_with?(route.path, "/api/") and
            not String.starts_with?(route.path, "/api/v1"),
          do: {route.verb, String.replace_prefix(route.path, "/api/", "/api/v1/")}

    v1 =
      for route <- Phoenix.Router.routes(EhosWeb.Router),
          String.starts_with?(route.path, "/api/v1/"),
          {route.verb, route.path} not in @v1_only,
          do: {route.verb, route.path}

    assert Enum.sort(old) == Enum.sort(v1)
    refute Enum.any?(old, &(&1 in @v1_only))
  end

  test "an old path answers as its /api/v1 route does, and says it is deprecated", %{conn: conn} do
    person = person_fixture()
    old = conn |> as(Scope.for_person(person)) |> get("/api/me/roles")
    new = build_conn() |> as(Scope.for_person(person)) |> get(~p"/api/v1/me/roles")

    assert json_response(old, 200) == json_response(new, 200)

    assert get_resp_header(old, "deprecation") == ["@1791676800"]
    assert get_resp_header(new, "deprecation") == []
  end

  test "an old path reads a document as sent, as its /api/v1 route does", %{conn: conn} do
    # Without the raw body at the old path, the controller would fail on a missing body.
    assert conn
           |> as(Scope.for_person(person_fixture()))
           |> put_req_header("content-type", "application/yaml")
           |> post("/api/ehos-yaml/check", "schema: ehos.yaml/v10\n")
           |> json_response(422) == %{
             "errors" => [
               %{
                 "line" => 1,
                 "message" =>
                   "ehos.yaml/v10 is not a version EHOS accepts; it accepts ehos.yaml/v1, ehos.yaml/v2, ehos.yaml/v3, ehos.yaml/v4, ehos.yaml/v5, ehos.yaml/v6, ehos.yaml/v7, ehos.yaml/v8, ehos.yaml/v9",
                 "path" => "schema"
               }
             ],
             "valid" => false
           }
  end

  test "does not list itself among the routes below it", %{conn: conn} do
    %{"routes" => routes} =
      conn |> as(Scope.for_person(person_fixture())) |> get(~p"/api/v1") |> json_response(200)

    refute Enum.any?(routes, &(&1["path"] == "/api/v1"))
  end
end
