defmodule EhosWeb.MeControllerLimitsTest do
  # #328: what a person's terminal reads of itself is limited to 600 calls a minute per principal.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Hammox

  setup :verify_on_exit!

  test "a principal over the limit is answered 429 in refusals.md's words, and reaches nothing",
       %{conn: conn} do
    person = person_fixture()
    {:ok, %{token: token}} = ehos_credential(person)
    mock_hit_once("me_api:#{person.id}", {:deny, 30_000})

    refused =
      conn |> put_req_header("authorization", "Bearer #{token}") |> get(~p"/api/v1/me/roles")

    assert get_resp_header(refused, "retry-after") == ["31"]

    assert json_response(refused, 429) == %{
             "error" => "too_many_calls",
             "message" => "Too many calls. Try again in 31 seconds."
           }
  end

  defp mock_hit_once(key, answer),
    do: expect(Ehos.RateLimitMock, :hit, fn ^key, 60_000, 600, 1 -> answer end)
end
