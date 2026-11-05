defmodule EhosWeb.PromotionReadersAPITest do
  # D-132 through EHOS's API (P-4): a promotion that would stop publishing a name another
  # application in production subscribes to is refused with its reasons, asked for as a break on
  # purpose with `break`, and approved only by someone who may approve both sides.
  use EhosWeb.ConnCase, async: true

  import Ehos.PromotionReadersFixtures
  import Hammox

  alias Ehos.Credentials

  @moduletag evidence: "FM-27"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup do
    c = two_applications()
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))
    Map.put(c, :v2, candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")])))
  end

  defp as(conn, scope) do
    {:ok, %{token: token}} = Credentials.issue(scope, :ehos)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp request(c, body \\ %{}) do
    build_conn()
    |> as(c.developer)
    |> post(
      ~p"/api/v1/applications/#{c.sales.name}/promotions",
      Map.merge(%{candidate: c.v2.id, environment: c.production.name}, body)
    )
  end

  test "a request that breaks a reader is refused with its reasons", c do
    body = json_response(request(c), 409)
    assert body["error"] == "would_be_refused"
    assert [reason] = body["refusals"]
    assert reason =~ v(c.sales, "placed.v1") and reason =~ c.office.name
  end

  test "a break on purpose is asked for, reviewed and approved by someone who may approve both",
       c do
    assert %{"promotion" => %{"id" => id, "break_reason" => "office follows"}} =
             json_response(request(c, %{break: "office follows"}), 201)

    review =
      build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}") |> json_response(200)

    assert [_broken] = review["breaks"]
    assert review["breaks_held"] == false
    assert review["approvable"] == false

    refused = build_conn() |> as(c.owner) |> post(~p"/api/v1/promotions/#{id}/approve", %{})
    assert json_response(refused, 409)["error"] == "readers_not_held"

    approved = build_conn() |> as(c.both) |> post(~p"/api/v1/promotions/#{id}/approve", %{})
    assert %{"promotion" => %{"state" => "approved"}} = json_response(approved, 200)
  end

  test "a break's reason that is not text of 1 to 1024 characters is invalid", c do
    body = json_response(request(c, %{break: ""}), 422)
    assert body["error"] == "invalid"
    assert body["fields"] == %{"break" => ["is text of 1 to 1024 characters"]}
  end
end
