defmodule EhosWeb.MeControllerLimitsTest do
  # #328: the rate limit changes the application's environment, so not alongside other tests.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  test "a principal over the limit is answered 429 in refusals.md's words, and reaches nothing",
       %{conn: conn} do
    limits = Application.get_env(:ehos, :rate_limits, %{})
    Application.put_env(:ehos, :rate_limits, %{me_api: %{limit: 2, window_ms: 60_000}})
    on_exit(fn -> Application.put_env(:ehos, :rate_limits, limits) end)

    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person_fixture()), :ehos)
    conn = put_req_header(conn, "authorization", "Bearer #{token}")

    assert conn |> get(~p"/api/me/roles") |> json_response(200)
    assert conn |> get(~p"/api/me/applications") |> json_response(200)

    refused = get(conn, ~p"/api/me/roles")
    assert [retry_after] = get_resp_header(refused, "retry-after")

    assert json_response(refused, 429) == %{
             "error" => "too_many_calls",
             "message" =>
               "Too many calls in the last minute. Try again in #{retry_after} seconds."
           }
  end
end
