defmodule EhosWeb.LicenseControllerTest do
  # D-212 (#2589): the installation's licenses through EHOS's API, from the functions the console's
  # License page calls: the reading and a license installed from its file.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{ClientMock, ReleaseMock, ServerMock, Store}

  @moduletag evidence: "D-212"

  @day 86_400
  @server "https://get-license.empowered.house"

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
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
             "features" => [
               %{"name" => "sso", "label" => "The example feature sso", "on" => true}
             ],
             "server" => nil,
             "registration" => nil,
             "report" => %{"full" => true, "next_at" => nil, "last" => nil},
             "enterprise_request" => nil,
             # #2751: when Enterprise ends, and from when it may be renewed.
             "enterprise" => %{
               "ends_at" => iso(c.now + 30 * @day),
               "days_left" => 30,
               "renewal_from" => iso(c.now - 30 * @day),
               "renewal_open" => true,
               "ended" => false,
               "notice" => "ending",
               "online" => false
             },
             # D-247 (#2924): the warning from 30 days before the end, in the console's words.
             "warning" => %{
               "state" => "ending",
               "threshold" => "days_30",
               "ends_at" => iso(c.now + 30 * @day),
               "date" => date(c.now + 30 * @day),
               "days_left" => 30,
               "closable" => true,
               "features" => [%{"name" => "sso", "label" => "The example feature sso"}],
               "message" =>
                 "The Enterprise license of this installation ends on #{day(c.now + 30 * @day)}. " <>
                   "Then the example feature sso adds nothing new. Install a new Enterprise " <>
                   "license on the License page, or with `ehosctl license install <file>`."
             },
             "lapses" => []
           }
  end

  test "after a lapse, the reading says so and names the day of each lapse", c do
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 30 * @day) end)
    post_license(c, claims(c.sub, c.now - 31 * @day))
    post_license(c, ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day))
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)

    reading = c.conn |> as(c.administrator) |> get(~p"/api/v1/license") |> json_response(200)

    sentence =
      "The Enterprise license ended on #{day(c.now - 2 * @day)}, so the example feature sso " <>
        "adds nothing new. What it set up still holds."

    assert reading["lapses"] == [
             %{
               "date" => date(c.now - 2 * @day),
               "features" => [%{"name" => "sso", "label" => "The example feature sso"}],
               "message" => sentence
             }
           ]

    assert reading["warning"]["state"] == "lapsed"

    assert reading["warning"]["message"] ==
             sentence <>
               " Install a new Enterprise license on " <>
               "the License page, or with `ehosctl license install <file>`."
  end

  defp post_license(c, claims) do
    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/license", %{"license" => sign(c.key, claims)})
           |> json_response(201)
  end

  defp date(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_date() |> Date.to_iso8601()

  defp day(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%-d %B %Y")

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

    test "a report now answers what it did beside the reading", c do
      assert {:ok, _license} =
               Licensing.install(
                 Scope.for_person(c.administrator),
                 sign(c.key, claims(c.sub, c.now))
               )

      mock_report(
        {:ok, %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}}
      )

      assert %{"state" => "ce", "refreshed" => %{"registration" => nil, "report" => "answered"}} =
               c.conn
               |> as(c.administrator)
               |> post(~p"/api/v1/license/refresh")
               |> json_response(200)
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

  # D-251, amended on 20 December 2026: what ehosctl's `license request-enterprise` and
  # `license show` read.
  describe "the Enterprise page" do
    setup do
      stub(ServerMock, :address, fn -> @server end)
      :ok
    end

    @tag evidence: "D-251"
    test "gives the page's address with a token the installation signed, and calls nothing", c do
      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

      %{"url" => url, "expires_at" => expires_at} =
        c.conn
        |> as(c.administrator)
        |> post(~p"/api/v1/license/enterprise-page")
        |> json_response(200)

      assert [@server <> "/enterprise", token] = String.split(url, "#")

      assert {true, payload, _jws} =
               JOSE.JWS.verify_strict(Store.identity().jwk, ["Ed25519"], token)

      header = token |> JOSE.JWS.peek_protected() |> Jason.decode!()
      claims = Jason.decode!(payload)

      assert header == %{
               "alg" => "Ed25519",
               "typ" => "ehos-enterprise-page+jwt",
               "kid" => c.sub
             }

      assert Enum.sort(Map.keys(claims)) == ~w(aud exp iat iss jti)
      assert claims["iss"] == c.sub
      assert claims["aud"] == @server <> "/enterprise"
      assert claims["exp"] == claims["iat"] + 600
      assert_in_delta claims["iat"], System.os_time(:second), 5
      assert expires_at == iso(claims["exp"])
    end

    @tag evidence: "D-251"
    test "gives a new token each time, also while an Enterprise license is in force", c do
      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, ee_claims(c.sub, c.now)))

      conn = as(c.conn, c.administrator)

      jtis =
        for _time <- 1..2 do
          conn
          |> post(~p"/api/v1/license/enterprise-page")
          |> json_response(200)
          |> Map.fetch!("url")
          |> String.split("#")
          |> List.last()
          |> JOSE.JWS.peek_payload()
          |> Jason.decode!()
          |> Map.fetch!("jti")
        end

      assert Enum.uniq(jtis) == jtis
    end

    @tag evidence: "D-251"
    test "is refused to an installation that holds no license, and to another person", c do
      assert c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/license/enterprise-page")
             |> json_response(409) == %{
               "error" => "unregistered",
               "message" => EhosWeb.LicenseLive.refusal(:unregistered)
             }

      assert c.conn
             |> as(person_fixture())
             |> post(~p"/api/v1/license/enterprise-page")
             |> json_response(403)
             |> Map.fetch!("error") == "forbidden"
    end

    @tag evidence: "D-251"
    test "the reading shows the state of the request that a report brought", c do
      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

      :ok = Store.enterprise_state_changed(waiting(c.now), c.now)

      assert c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/license")
             |> json_response(200)
             |> Map.fetch!("enterprise_request") == waiting_json(c.now)
    end
  end

  defp waiting(now) do
    %{
      id: "request-1",
      state: :waiting,
      asked_at: now,
      terms_agreed: false,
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
      "terms_agreed" => false,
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
