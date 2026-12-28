defmodule EhosWeb.SignIn.EiRecipientTokenTest do
  # D-EI: a recipient of the `ei` role takes its credential with the client credentials grant, by an
  # assertion whose `kid` names one of its live keys, for the role's address alone; every refusal is
  # recorded within D-145's bound, and the credential reaches nothing else of EHOS.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiRecipientsFixtures
  import Ehos.RateLimits
  import EhosWeb.SignInFlow, only: [token: 1]
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.EiRecipients
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"
  @exchange "urn:ietf:params:oauth:grant-type:token-exchange"
  @access_token "urn:ietf:params:oauth:token-type:access_token"
  @invalid_client %{
    "error" => "invalid_client",
    "error_description" => "client authentication failed"
  }

  setup :verify_on_exit!

  setup do
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    file = ei_recipient_fixture(admin)
    %{admin: admin, key_file: file, client_id: "recipient:" <> file.recipient_id}
  end

  describe "a recipient's credential" do
    test "is for the role's address, names the key that signed, and is recorded", c do
      conn = request(c)
      body = json_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert Map.keys(body) |> Enum.sort() == ["access_token", "expires_in", "token_type"]
      assert {body["token_type"], body["expires_in"]} == {"Bearer", 600}

      {:ok, claims} = Credentials.verify(body["access_token"], ei_address())

      assert Map.take(claims, ["sub", "cap", "client_id", "ehos_key"]) == %{
               "sub" => c.key_file.recipient_id,
               "cap" => [],
               "client_id" => c.client_id,
               "ehos_key" => c.key_file.private_jwk["kid"]
             }

      assert claims["exp"] - claims["iat"] == 600

      assert [%Event{} = event] = rows(:allowed)

      assert {event.actor_id, event.subject_id, event.via} ==
               {c.key_file.recipient_id, c.key_file.recipient_id, :ei}

      assert Map.take(event.details, ["audience", "client_id", "kid"]) == %{
               "audience" => ei_address(),
               "client_id" => c.client_id,
               "kid" => c.key_file.private_jwk["kid"]
             }
    end

    test "takes the role's address as its resource, byte for byte, and no other", c do
      assert c |> request(%{"resource" => ei_address()}) |> json_response(200)

      for resource <- [
            String.trim_trailing(ei_address(), "/"),
            Credentials.issuer(),
            "https://ledger.production.ehos.test"
          ] do
        assert c |> request(%{"resource" => resource}) |> json_response(400) == %{
                 "error" => "invalid_target",
                 "error_description" => "the only resource is the ei role's address"
               }
      end

      assert c |> request(%{"scope" => "openid"}) |> json_response(400) == %{
               "error" => "invalid_scope",
               "error_description" => "client_credentials takes no scope"
             }

      assert length(refused("invalid_target")) == 3
      assert [_scope] = refused("invalid_scope")
    end

    test "is refused as invalid_target while the installation runs no ei role", c do
      stub_ei_address(nil)

      assert c |> request() |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "the only resource is the ei role's address"
             }
    end

    test "reaches neither EHOS's API nor userinfo", c do
      access_token = c |> request() |> json_response(200) |> Map.fetch!("access_token")

      for path <- [~p"/api/v1/people", ~p"/api/v1/ei-recipients", ~p"/oauth/userinfo"] do
        conn =
          build_conn()
          |> put_req_header("authorization", "Bearer #{access_token}")
          |> get(path)

        assert conn.status == 401, path
      end
    end
  end

  describe "a refused assertion" do
    test "is one with no kid, or a kid of the recipient's other key", c do
      second = ei_key_fixture(c.admin, c.key_file)

      assert c
             |> request(%{}, ei_assertion(c.key_file, %{}, %{"kid" => nil}))
             |> json_response(401) ==
               @invalid_client

      # Signed by the first key, naming the second, which is live too.
      other_kid = %{"kid" => second.private_jwk["kid"]}

      assert c |> request(%{}, ei_assertion(c.key_file, %{}, other_kid)) |> json_response(401) ==
               @invalid_client

      assert c |> request(%{}, ei_assertion(second)) |> json_response(200)
      assert length(refused("invalid_client")) == 2
    end

    test "is one by a removed key, an expired key or a removed recipient", c do
      kid = c.key_file.private_jwk["kid"]

      second = ei_key_fixture(c.admin, c.key_file, 1)
      {:ok, _} = EiRecipients.remove_key(c.admin, c.key_file.recipient_id, kid)

      assert c |> request() |> json_response(401) == @invalid_client
      assert c |> request(%{}, ei_assertion(second)) |> json_response(200)

      later = DateTime.add(DateTime.utc_now(), 2, :day)
      stub(Ehos.ClockMock, :utc_now, fn -> later end)
      assert c |> request(%{}, ei_assertion(second)) |> json_response(401) == @invalid_client

      third = ei_recipient_fixture(c.admin)
      {:ok, _} = EiRecipients.remove(c.admin, third.recipient_id)

      assert c |> request(%{}, ei_assertion(third)) |> json_response(401) == @invalid_client

      assert Enum.map(refused("invalid_client"), & &1.actor_id) |> Enum.sort() ==
               Enum.sort([c.key_file.recipient_id, c.key_file.recipient_id, third.recipient_id])
    end

    test "is one signed by another recipient's key, or replayed", c do
      other = ei_recipient_fixture(c.admin)
      # Another recipient's key, named by its kid, for this recipient's client id.
      claims = %{"iss" => c.client_id, "sub" => c.client_id}
      forged = %{other | recipient_id: c.key_file.recipient_id}

      assert c |> request(%{}, ei_assertion(forged, claims)) |> json_response(401) ==
               @invalid_client

      assertion = ei_assertion(c.key_file)
      assert c |> request(%{}, assertion) |> json_response(200)
      assert c |> request(%{}, assertion) |> json_response(401) == @invalid_client
    end

    test "is one for a recipient EHOS does not have, counted in one bucket", c do
      stub_hits()
      unknown = %{c.key_file | recipient_id: Ecto.UUID.generate()}

      assert c |> request(%{}, ei_assertion(unknown)) |> json_response(401) == @invalid_client
      assert_received {:hit, "credential.issue_refused:recipient:", 60_000, 60, 1}

      assert [%Event{actor_id: nil, via: :api}] = refused("invalid_client")
    end

    test "past 60 a minute of one recipient, refusals are counted but not recorded", c do
      key = "credential.issue_refused:recipient:" <> c.key_file.recipient_id
      stub_hits(%{key => {:deny, 30_000}})

      assert c
             |> request(%{}, ei_assertion(c.key_file, %{}, %{"kid" => nil}))
             |> json_response(401) ==
               @invalid_client

      assert_received {:hit, ^key, 60_000, 60, 1}
      assert refused("invalid_client") == []
    end
  end

  describe "the grants of a recipient" do
    test "are the client credentials grant alone, limited to 60 requests a minute", c do
      for grant <- ["authorization_code", "refresh_token"] do
        assert c |> request(%{"grant_type" => grant}) |> json_response(400) == %{
                 "error" => "unauthorized_client",
                 "error_description" => "this client may not use #{grant}"
               }
      end

      assert c
             |> request(%{
               "grant_type" => @exchange,
               "subject_token_type" => @access_token,
               "subject_token" => "a-token",
               "audience" => "ehos"
             })
             |> json_response(400) == %{
               "error" => "unauthorized_client",
               "error_description" => "this client is no application's"
             }

      # Nor is it a client of sign-in.
      conn =
        get(build_conn(), ~p"/oauth/authorize", %{
          "client_id" => c.client_id,
          "response_type" => "code",
          "redirect_uri" => ei_address() <> "callback",
          "scope" => "openid",
          "code_challenge" => String.duplicate("a", 43),
          "code_challenge_method" => "S256",
          "nonce" => "n"
        })

      assert html_response(conn, 400) =~
               "EHOS does not know the application of this sign-in request"

      bucket = "token:" <> c.client_id
      stub_hits(%{bucket => {:deny, 30_000}})

      conn = request(c)
      assert get_resp_header(conn, "retry-after") == ["30"]

      assert json_response(conn, 429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }

      assert_received {:hit, ^bucket, 60_000, 60, 1}
    end
  end

  # D-262: the address is past its limit of refused credentials, and a good assertion is no refusal.
  test "past its address's limit, a refused assertion is told to wait, and a good one is answered",
       c do
    stub(EhosWeb.SettingsMock, :client_addresses?, fn -> true end)

    stub(Ehos.RateLimitMock, :hit, fn
      "anonymous:refused_credentials:" <> _address, _window, _limit, _increment -> {:deny, 9_000}
      key, window, limit, increment -> Ehos.RateLimitImpl.hit(key, window, limit, increment)
    end)

    conn = request(c, %{}, "not-an-assertion")
    assert get_resp_header(conn, "retry-after") == ["9"]
    assert %{"error" => "slow_down"} = json_response(conn, 429)

    assert %{"access_token" => _token} = c |> request() |> json_response(200)
  end

  test "the private half of a key is in no log line", c do
    log =
      capture_log([level: :debug], fn ->
        file = ei_recipient_fixture(c.admin)
        assert c |> request(%{}, ei_assertion(file)) |> json_response(200)
        send(self(), {:file, file})
      end)

    assert_received {:file, file}
    refute log =~ file.private_jwk["d"]
  end

  defp request(c, extra \\ %{}, assertion \\ nil) do
    %{
      "grant_type" => "client_credentials",
      "client_assertion_type" => @assertion_type,
      "client_assertion" => assertion || ei_assertion(c.key_file)
    }
    |> Map.merge(extra)
    |> token()
  end

  defp rows(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "credential.issue" and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  defp refused(reason),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "credential.issue" and e.outcome == :refused and e.reason == ^reason,
          order_by: e.occurred_at
      )
end
