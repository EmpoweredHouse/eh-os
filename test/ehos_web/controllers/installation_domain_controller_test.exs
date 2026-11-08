defmodule EhosWeb.InstallationDomainControllerTest do
  # D-158, D-162 (#1282): the company's DNS records for the installation through EHOS's API, from
  # the function the console's page calls, and a check now.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.DNSZone

  @moduletag :capture_log

  @host "ehos.test"

  setup :verify_on_exit!

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    mock_list_address_certificates([])
    %{operator: operator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "checks the records now and gives each with its state", c do
    mock_domain_records(DNSZone.values(@host))
    DNSZone.stub(%{DNSZone.made(@host) | {@host, :a} => ["198.51.100.7"]}, host: @host)

    reading =
      c.conn
      |> as(c.operator)
      |> post(~p"/api/v1/installation/domain/check")
      |> json_response(200)

    assert %{
             "host" => @host,
             "public_certificates" => true,
             "known" => true,
             "zone" => "test",
             "servers" => ["ns1.dns.example"],
             "checked_by" => checked_by,
             "error" => nil,
             "problems" => [],
             "addresses" => []
           } = reading

    assert checked_by == c.operator.email

    assert hd(reading["records"]) == %{
             "name" => @host,
             "type" => "A",
             "value" => "203.0.113.10",
             "purpose" => "Sends the console's host to the server.",
             "without" =>
               "Without it, no person and no pipeline reaches the console at this host.",
             "state" => "other",
             "found" => ["198.51.100.7"],
             "advice" =>
               "Your name servers give 198.51.100.7 in place of this value. Change the value."
           }

    assert c.conn |> as(c.operator) |> get(~p"/api/v1/installation/domain") |> json_response(200) ==
             reading
  end

  test "refuses a check within a minute of the last, with when to ask again", c do
    mock_domain_records(DNSZone.values(@host))
    DNSZone.stub(DNSZone.made(@host), host: @host)

    c.conn |> as(c.operator) |> post(~p"/api/v1/installation/domain/check") |> json_response(200)
    conn = build_conn() |> as(c.operator) |> post(~p"/api/v1/installation/domain/check")

    assert %{"error" => "too_soon", "retry_after" => seconds} = json_response(conn, 429)
    assert get_resp_header(conn, "retry-after") == [Integer.to_string(seconds)]
  end

  test "refuses a check on an installation without public certificates", c do
    mock_domain_records(:off)

    assert c.conn
           |> as(c.operator)
           |> post(~p"/api/v1/installation/domain/check")
           |> json_response(409) ==
             %{
               "error" => "not_public",
               "message" =>
                 "This installation has no public certificates, so it has no DNS records to check."
             }
  end

  test "refuses a check when the chart gave no values", c do
    mock_domain_records(:unknown)

    assert c.conn
           |> as(c.operator)
           |> post(~p"/api/v1/installation/domain/check")
           |> json_response(409) == %{
             "error" => "values_unknown",
             "message" =>
               "EHOS does not know the values of the DNS records. Run ehosctl install again, with ehosctl 0.37 or later, to give them."
           }
  end

  test "refuses someone without a platform capability", c do
    person = person_fixture()

    for request <- [
          &get(&1, ~p"/api/v1/installation/domain"),
          &post(&1, ~p"/api/v1/installation/domain/check")
        ] do
      assert c.conn |> as(person) |> request.() |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "Reading or checking the DNS records of the installation needs one of ehos.application.register, ehos.application.deploy, ehos.release.approve, ehos.environment.manage, ehos.environment.remove_production, ehos.resource.manage."
             }
    end
  end

  defp mock_domain_records(said),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> said end)

  defp mock_list_address_certificates(certificates),
    do:
      stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates ->
        {:ok, certificates}
      end)
end
