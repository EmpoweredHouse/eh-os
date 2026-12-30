defmodule EhosWeb.EiRecipientControllerTest do
  # D-EI: the recipients of the `ei` role and their keys, through EHOS's API: the key file answered
  # once and kept by no cache, the list, a second key and the removals, each refused to anyone who
  # is not the installation administrator, and a new recipient refused as `enterprise_required`
  # without an Enterprise license that names the feature (D-260).
  #
  # Not async: the licensing node's process runs under its own name, as a release starts it, and
  # reads the clock and the database the test owns, as global mocks and a shared sandbox give them.
  use EhosWeb.ConnCase, async: false, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiLicenseFixtures
  import Ehos.EiRecipientsFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.EiRecipients.Key
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  setup :verify_on_exit!

  setup do
    licensing = start_licensing()
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    license(licensing, admin, until: 10)
    %{administrator: administrator, admin: admin, licensing: licensing}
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
    added_at = Repo.get_by!(Key, kid: kid).inserted_at |> DateTime.to_iso8601()

    listed = %{
      "id" => id,
      "name" => name,
      "clientId" => "recipient:" <> id,
      "address" => ei_address(),
      "pseudonymGeneration" => 1,
      "lastEnd" => file["notAfter"],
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
                 "name. Turn the role on with ehosctl install --version <the version that runs> " <>
                 "--ei, or with the chart value ei.enabled, then try again."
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

    assert not_after == "2031-01-15T00:00:00Z"
  end

  test "after the Enterprise license ended, refuses a recipient and a key that ends later, and takes a key that replaces one",
       c do
    id = post_recipient(c)["recipient"]["id"]
    after_days(c.licensing, 20)

    for {path, body} <- [
          {~p"/api/v1/ei-recipients", %{"name" => unique_recipient_name()}},
          {~p"/api/v1/ei-recipients/#{id}/keys", %{"expiresInDays" => 346}}
        ] do
      assert c.conn |> as(c.administrator) |> post(path, body) |> json_response(409) == %{
               "error" => "enterprise_required",
               "feature" => "empowered_intelligence_export",
               "state" => "lapsed",
               "message" =>
                 "The Enterprise license ended on 25 January 2030, so export to Empowered " <>
                   "Intelligence adds nothing new. What it set up still holds. Install a new " <>
                   "Enterprise license on the License page, or with `ehosctl license install " <>
                   "<file>`."
             }
    end

    assert %{"notAfter" => "2031-01-15T00:00:00Z"} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/ei-recipients/#{id}/keys", %{"expiresInDays" => 345})
             |> json_response(201)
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
