defmodule EhosWeb.LicenseControllerTest do
  # D-212 (#2589): the installation's licenses through EHOS's API, from the functions the console's
  # License page calls: the reading and a license installed from its file.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Licensing
  alias Ehos.Licensing.{ClientMock, ReleaseMock, ServerMock}

  @moduletag evidence: "D-212"

  @day 86_400
  @asked_claims %{"legal_name" => "Kestrow Ltd", "country" => "PL", "contact" => "it@example.com"}

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> ["sso"] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    %{
      administrator: administrator,
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now())
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "installs a license and reads it back", c do
    claims = ee_claims(c.sub, c.now, features: ["sso"])

    installed =
      c.conn
      |> as(c.administrator)
      |> post(~p"/api/v1/license", %{"license" => sign(c.key, claims)})
      |> json_response(201)

    assert installed == %{
             "jti" => claims["jti"],
             "edition" => "ee",
             "org" => "Kestrow",
             "features" => ["sso"],
             "report" => 7,
             "issued_at" => iso(c.now),
             "not_before" => iso(c.now),
             "expires_at" => iso(c.now + 30 * @day),
             "in_force" => true
           }

    assert c.conn |> as(c.administrator) |> get(~p"/api/v1/license") |> json_response(200) == %{
             "identifier" => c.sub,
             "state" => "ee",
             "in_force" => installed,
             "licenses" => [installed],
             "known_features" => ["sso"],
             "server" => nil,
             "registration" => nil,
             "report" => %{"full" => true, "next_at" => nil, "last" => nil},
             "enterprise_request" => nil,
             "enterprise_request_sent" => nil
           }
  end

  test "refuses a license that fails the check, with the console's sentence", c do
    body =
      c.conn
      |> as(c.administrator)
      |> post(~p"/api/v1/license", %{"license" => "not a license"})
      |> json_response(422)

    assert body == %{
             "error" => "malformed",
             "message" => EhosWeb.LicenseLive.refusal(:malformed)
           }

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/license", %{})
           |> json_response(422)
           |> Map.fetch!("error") == "malformed"
  end

  test "a person without ehos.license.manage may neither read nor install", c do
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    assert c.conn |> as(person) |> get(~p"/api/v1/license") |> json_response(403) ==
             %{"error" => "forbidden", "message" => EhosWeb.LicenseLive.refusal(:forbidden)}

    assert c.conn
           |> as(person)
           |> post(~p"/api/v1/license", %{"license" => sign(c.key, claims(c.sub, c.now))})
           |> json_response(403)
           |> Map.fetch!("error") == "forbidden"
  end

  describe "the license server" do
    setup do
      stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
      :ok
    end

    test "registers: the code to enter at the address", c do
      mock_device_authorization()

      body =
        c.conn |> as(c.administrator) |> post(~p"/api/v1/license/register") |> json_response(201)

      assert %{
               "user_code" => "KQTR-WMZB",
               "verification_uri" => "https://get-license.empowered.house/register",
               "verification_uri_complete" => nil,
               "state" => "pending",
               "expires_at" => _end
             } = body
    end

    test "a report now: refused while unregistered, a failed call with 502", c do
      assert c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/license/refresh")
             |> json_response(409) ==
               %{
                 "error" => "unregistered",
                 "message" => EhosWeb.LicenseLive.refusal(:unregistered)
               }

      assert {:ok, _license} =
               Licensing.install(
                 Scope.for_person(c.administrator),
                 sign(c.key, claims(c.sub, c.now))
               )

      mock_report({:error, :timeout})

      assert c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/license/refresh")
             |> json_response(502) ==
               %{
                 "error" => "license_server",
                 "message" => EhosWeb.LicenseLive.refusal({:license_server, :timeout})
               }
    end

    test "turns the full report off and on", c do
      conn = as(c.conn, c.administrator)

      assert conn |> put(~p"/api/v1/license/report", %{"report" => "off"}) |> json_response(200) ==
               %{"full" => false, "next_at" => nil, "last" => nil}

      assert conn |> put(~p"/api/v1/license/report", %{"report" => "on"}) |> json_response(200) ==
               %{"full" => true, "next_at" => nil, "last" => nil}

      assert conn
             |> put(~p"/api/v1/license/report", %{"report" => "maybe"})
             |> json_response(422)
             |> Map.fetch!("error") == "invalid_report"
    end
  end

  # D-251: what ehosctl's `license request-enterprise` and `license show` read.
  describe "an Enterprise request" do
    setup c do
      stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

      :ok
    end

    @tag evidence: "D-251"
    test "asks with the legal name, the country and a contact, and the reading shows it", c do
      expect(ClientMock, :enterprise_request, fn _server, request, _opts ->
        claims = request |> JOSE.JWS.peek_payload() |> Jason.decode!()
        assert Map.take(claims, ~w(legal_name country contact)) == @asked_claims
        {:ok, waiting(c.now)}
      end)

      conn = as(c.conn, c.administrator)

      assert conn
             |> post(~p"/api/v1/license/enterprise-request", %{
               "legal_name" => "Kestrow Ltd",
               "country" => "pl",
               "contact" => "it@example.com",
               "other" => "ignored"
             })
             |> json_response(201) == waiting_json(c.now)

      reading = conn |> get(~p"/api/v1/license") |> json_response(200)
      assert reading["enterprise_request"] == waiting_json(c.now)

      assert %{
               "legal_name" => "Kestrow Ltd",
               "country" => "PL",
               "contact" => "it@example.com",
               "result" => "ok",
               "sent_at" => _sent_at
             } = reading["enterprise_request_sent"]
    end

    @tag evidence: "D-251"
    test "refuses a field out of bounds with 422, and an open request with 409", c do
      conn = as(c.conn, c.administrator)

      assert conn
             |> post(~p"/api/v1/license/enterprise-request", %{
               "legal_name" => "Kestrow Ltd",
               "country" => "Poland"
             })
             |> json_response(422) == %{
               "error" => "invalid_country",
               "message" => EhosWeb.LicenseLive.refusal(:invalid_country)
             }

      expect(ClientMock, :enterprise_request, fn _server, _request, _opts ->
        {:error, {:request_open, waiting(c.now)}}
      end)

      assert conn
             |> post(~p"/api/v1/license/enterprise-request", %{
               "legal_name" => "Kestrow Ltd",
               "country" => "PL"
             })
             |> json_response(409)
             |> Map.fetch!("error") == "request_open"

      assert conn
             |> get(~p"/api/v1/license")
             |> json_response(200)
             |> Map.fetch!("enterprise_request") ==
               waiting_json(c.now)
    end
  end

  # D-251, amended on 19 December 2026: no call while an EE license is in force.
  @tag evidence: "D-251"
  test "refuses an Enterprise request with 409 while an Enterprise license is in force, not a report",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    {:ok, _license} =
      Licensing.install(Scope.for_person(c.administrator), sign(c.key, ee_claims(c.sub, c.now)))

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/license/enterprise-request", %{
             "legal_name" => "Kestrow Ltd",
             "country" => "PL"
           })
           |> json_response(409) == %{
             "error" => "enterprise_held",
             "message" => EhosWeb.LicenseLive.refusal(:enterprise_held)
           }

    # A report now still goes: it brings the license that renews or replaces this one.
    mock_report({:error, :timeout})

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/license/refresh")
           |> json_response(502)
           |> Map.fetch!("error") == "license_server"
  end

  defp waiting(now) do
    %{
      id: "request-1",
      state: :waiting,
      asked_at: now,
      decide_by: now + 2 * @day,
      license_by: nil,
      license: nil,
      reason: nil
    }
  end

  defp waiting_json(now) do
    %{
      "id" => "request-1",
      "state" => "waiting",
      "asked_at" => iso(now),
      "decide_by" => iso(now + 2 * @day),
      "license_by" => nil,
      "license" => nil,
      "reason" => nil
    }
  end

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  defp mock_device_authorization do
    expect(ClientMock, :device_authorization, fn _server, _form, _opts ->
      {:ok,
       %{
         device_code: "device-code",
         user_code: "KQTR-WMZB",
         verification_uri: "https://get-license.empowered.house/register",
         verification_uri_complete: nil,
         expires_in: 900,
         interval: 5
       }}
    end)
  end

  defp mock_report(result),
    do: expect(ClientMock, :report, fn _server, _report, _opts -> result end)
end
