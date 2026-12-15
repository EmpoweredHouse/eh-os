defmodule EhosWeb.LicenseControllerTest do
  # D-212 (#2589): the installation's licenses through EHOS's API, from the functions the console's
  # License page calls: the reading and a license installed from its file.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Licensing
  alias Ehos.Licensing.ReleaseMock

  @moduletag evidence: "D-212"

  @day 86_400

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
             "known_features" => ["sso"]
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

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()
end
