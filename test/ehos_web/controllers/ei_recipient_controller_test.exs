defmodule EhosWeb.EiRecipientControllerTest do
  # D-EI: the recipients of the `ei` role and their keys, through EHOS's API: the key file answered
  # once and kept by no cache, the list, a second key and the removals, each refused to anyone who
  # is not the installation administrator.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiRecipientsFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Credentials
  alias Ehos.EiRecipients.Key
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  setup :verify_on_exit!

  setup do
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "adds a recipient with its key file, lists it, and removes it", c do
    name = unique_recipient_name()

    conn =
      c.conn
      |> as(c.administrator)
      |> post(~p"/api/v1/ei-recipients", %{"name" => name, "expiresInDays" => 30})

    assert get_resp_header(conn, "cache-control") == ["no-store"]
    file = json_response(conn, 201)
    %{"recipient" => %{"id" => id}, "privateJwk" => %{"kid" => kid} = private} = file

    assert Map.delete(file, "notAfter") == %{
             "format" => "ehos.ei_key/v1",
             "recipient" => %{"id" => id, "name" => name},
             "clientId" => "recipient:" <> id,
             "tokenEndpoint" => Credentials.issuer() <> "/oauth/token",
             "roleAddress" => ei_address(),
             "privateJwk" => private
           }

    assert Map.keys(private) |> Enum.sort() == ["crv", "d", "kid", "kty", "x"]
    added_at = Repo.get!(Key, kid).inserted_at |> DateTime.to_iso8601()

    listed = %{
      "id" => id,
      "name" => name,
      "clientId" => "recipient:" <> id,
      "address" => ei_address(),
      "pseudonymGeneration" => 1,
      "keys" => [%{"kid" => kid, "notAfter" => file["notAfter"], "addedAt" => added_at}]
    }

    %{"recipients" => recipients} =
      c.conn |> as(c.administrator) |> get(~p"/api/v1/ei-recipients") |> json_response(200)

    assert Enum.find(recipients, &(&1["id"] == id)) == listed
    refute inspect(recipients) =~ private["d"]

    assert c.conn
           |> as(c.administrator)
           |> delete(~p"/api/v1/ei-recipients/#{id}")
           |> json_response(200) == listed

    assert c.conn
           |> as(c.administrator)
           |> delete(~p"/api/v1/ei-recipients/#{id}")
           |> json_response(404) == %{
             "error" => "not_found",
             "message" => "EHOS has no such recipient or key. List the recipients to see them."
           }
  end

  test "adds a second key with its key file, refuses a third, and removes one", c do
    id = post_recipient(c)["recipient"]["id"]

    conn = c.conn |> as(c.administrator) |> post(~p"/api/v1/ei-recipients/#{id}/keys")
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    second = json_response(conn, 201)
    assert second["recipient"]["id"] == id
    kid = second["privateJwk"]["kid"]

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/ei-recipients/#{id}/keys")
           |> json_response(409) == %{
             "error" => "two_keys",
             "message" =>
               "This recipient has two live keys already. Remove the key it no longer uses, " <>
                 "then add the new key."
           }

    assert %{"kid" => ^kid, "notAfter" => _, "addedAt" => _} =
             c.conn
             |> as(c.administrator)
             |> delete(~p"/api/v1/ei-recipients/#{id}/keys/#{kid}")
             |> json_response(200)
  end

  test "refuses a name taken, an expiry out of range, and a role not running", c do
    file = post_recipient(c)
    name = file["recipient"]["name"]

    assert %{"error" => "taken"} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/ei-recipients", %{"name" => name})
             |> json_response(409)

    assert %{"error" => "invalid_expiry"} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/ei-recipients", %{
               "name" => unique_recipient_name(),
               "expiresInDays" => 400
             })
             |> json_response(422)

    stub_ei_address(nil)

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/ei-recipients", %{"name" => unique_recipient_name()})
           |> json_response(409) == %{
             "error" => "not_enabled",
             "message" =>
               "This installation does not run the ei role, so a key file has no address to " <>
                 "name. Turn the role on with the chart value ei.enabled, then try again."
           }
  end

  # A key with no life named lives 365 days, so a life EHOS did not read must not count as none.
  test "refuses a life it did not read, and adds no key", c do
    id = post_recipient(c)["recipient"]["id"]
    path = "/api/v1/ei-recipients/#{id}/keys"
    json = {"content-type", "application/json"}
    form = {"content-type", "application/x-www-form-urlencoded"}

    for {body, headers} <- [
          {~s({"expiresInDays": 7}), [{"content-type", "text/plain"}]},
          {~s({"expiresInDays": 7}), []},
          {~s({"expiresInDays": 7}), [form]},
          {~s({"expiresInDay": 7}), [json]},
          {~s([7]), [json]}
        ] do
      assert %{"error" => "invalid", "message" => message} =
               c.administrator |> unparsed(path, body, headers) |> json_response(422)

      assert message =~ "expiresInDays", inspect({body, headers})
    end

    assert %{"error" => "invalid"} =
             c.administrator
             |> unparsed(
               "/api/v1/ei-recipients",
               ~s({"name": "#{unique_recipient_name()}", "expiresInDay": 7}),
               [json]
             )
             |> json_response(422)

    assert %{"recipients" => recipients} =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/ei-recipients")
             |> json_response(200)

    assert [%{"keys" => [_first]}] = recipients

    # No body names no life, and is a key of 365 days.
    assert %{"notAfter" => not_after} =
             c.administrator |> unparsed(path, "", []) |> json_response(201)

    {:ok, not_after, 0} = DateTime.from_iso8601(not_after)
    assert DateTime.diff(not_after, DateTime.utc_now(), :day) in 364..365
  end

  test "refuses every route to a person who is not the installation administrator", c do
    id = post_recipient(c)["recipient"]["id"]
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    kid = "a-kid"

    for {method, path} <- [
          {:get, ~p"/api/v1/ei-recipients"},
          {:post, ~p"/api/v1/ei-recipients"},
          {:delete, ~p"/api/v1/ei-recipients/#{id}"},
          {:post, ~p"/api/v1/ei-recipients/#{id}/keys"},
          {:delete, ~p"/api/v1/ei-recipients/#{id}/keys/#{kid}"}
        ] do
      conn = c.conn |> as(operator) |> dispatch(@endpoint, method, path, %{"name" => "x"})

      assert json_response(conn, 403)["error"] == "forbidden", "#{method} #{path}"
    end
  end

  test "the private half is in no log line of the request", c do
    log = capture_log([level: :debug], fn -> send(self(), {:file, post_recipient(c)}) end)
    assert_received {:file, file}
    refute log =~ file["privateJwk"]["d"]
  end

  # Through the endpoint with these headers alone: Phoenix's `dispatch/5` needs a content type.
  defp unparsed(person, path, body, headers) do
    {:ok, %{token: token}} = ehos_credential(person)
    conn = Plug.Test.conn(:post, path, body)

    @endpoint.call(
      %{conn | req_headers: [{"authorization", "Bearer #{token}"} | headers]},
      @endpoint.init([])
    )
  end

  defp post_recipient(c) do
    c.conn
    |> as(c.administrator)
    |> post(~p"/api/v1/ei-recipients", %{"name" => unique_recipient_name()})
    |> json_response(201)
  end
end
