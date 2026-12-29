defmodule EhosWeb.APIRateLimitsTest do
  # #1388: every route of EHOS's API has a rate limit, under /api/v1 and under /api.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Hammox

  # Each has the plug: `every pipeline that is said to have a limit` below holds it to that.
  @rate_limited ~w(platform_api documents_api me_api people_api deployment_identity_api
                   api_sending_mail grants_api discovery_api api_unknown_path)a

  setup :verify_on_exit!

  test "every route of the API passes through a pipeline with a rate limit" do
    routes = Enum.filter(EhosWeb.Router.__routes__(), &api?(&1.path))

    unlimited =
      for route <- routes,
          pipelines = pipelines(route),
          Enum.all?(pipelines, &(&1 not in @rate_limited)),
          do: {route.verb, route.path}

    assert routes != []
    assert unlimited == []
  end

  test "every pipeline that is said to have a limit refuses a call the limiter denies" do
    stub(Ehos.RateLimitMock, :hit, fn _key, _window_ms, _limit, _increment -> {:deny, 1_000} end)

    # Some of these pipelines authenticate the caller before they count, others come after one that did.
    {:ok, %{token: token}} = ehos_credential(person_fixture())

    for pipeline <- @rate_limited do
      conn =
        build_conn(:get, "/api/v1")
        |> put_req_header("authorization", "Bearer #{token}")
        |> Plug.Conn.assign(:current_scope, %{person: %{id: "a-person"}})
        |> then(&apply(EhosWeb.Router, pipeline, [&1, []]))

      assert {pipeline, conn.status, conn.halted} == {pipeline, 429, true}
    end
  end

  for path <- ["/api/v1/ehos-yaml/check", "/api/v1/applications/manifests"] do
    test "a person over the limit is answered 429 at #{path}, and the document is not validated",
         %{
           conn: conn
         } do
      person = person_fixture()
      {:ok, %{token: token}} = ehos_credential(person)
      mock_hit_once("document_checks:#{person.id}", {:deny, 30_000})

      refused =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> post(unquote(path), %{})

      assert get_resp_header(refused, "retry-after") == ["31"]

      assert json_response(refused, 429) == %{
               "error" => "too_many_calls",
               "message" => "Too many calls. Try again in 31 seconds."
             }
    end
  end

  defp api?(path), do: path == "/api" or String.starts_with?(path, "/api/")

  defp pipelines(%{verb: verb, path: path}) do
    method = if verb == :*, do: "GET", else: verb |> Atom.to_string() |> String.upcase()
    concrete = String.replace(path, ~r{[:*]\w+}, "x")
    Phoenix.Router.route_info(EhosWeb.Router, method, concrete, "localhost").pipe_through
  end

  defp mock_hit_once(key, answer),
    do: expect(Ehos.RateLimitMock, :hit, fn ^key, 60_000, 60, 1 -> answer end)
end
