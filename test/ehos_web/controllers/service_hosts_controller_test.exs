defmodule EhosWeb.ServiceHostsControllerTest do
  # D-175 (#1619): through EHOS's API, both sides of a service agreement see the hosts outside that
  # a utility service names there, the application's side agrees and withdraws where it names one,
  # and the deployments of an application there give the hosts it reaches through each service.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Repo

  @moduletag evidence: "D-175"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()

    mock_apply_application_ok()
    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn _spec -> :ok end)

    service = "invoice-pdf-#{System.unique_integer([:positive])}"
    caller = "office-#{System.unique_integer([:positive])}"

    {:ok, _} = Deployments.deploy(admin, target, @image, service_manifest(service))
    {:ok, _} = Deployments.deploy(admin, target, @image, caller_manifest(caller, service))

    owner = person_fixture()

    bind_role(
      owner,
      "ehos.process_owner",
      {:application, Applications.get_application_by_name(caller).id}
    )

    %{
      administrator: administrator,
      owner: owner,
      target: target,
      service: service,
      caller: caller,
      service_base: "/api/v1/applications/#{service}/environments/#{target.name}",
      caller_base: "/api/v1/applications/#{caller}/environments/#{target.name}"
    }
  end

  defp service_manifest(name) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => %{"egress" => [%{"host" => "api.office.example.org", "port" => 443}]}
    })
  end

  defp caller_manifest(name, service) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "needs" => %{"services" => [%{"name" => service}]}
    })
    |> Jason.encode!()
  end

  defp call(person, method, path, body \\ nil) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")

    if body,
      do: dispatch(conn, @endpoint, method, path, Jason.encode!(body)),
      else: dispatch(conn, @endpoint, method, path)
  end

  @shown %{"hosts" => ["api.office.example.org:443"]}

  defp outcomes(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          order_by: e.occurred_at,
          select: {e.outcome, e.reason}
      )

  test "the application's side agrees and withdraws, and both sides see the hosts", c do
    call(c.administrator, :post, c.service_base <> "/callers/#{c.caller}")

    assert %{"requests" => [waiting]} =
             c.owner |> call(:get, c.caller_base <> "/services") |> json_response(200)

    assert %{
             "hosts" => ["api.office.example.org:443"],
             "application_side" => "waiting",
             "agreed" => true,
             "holds" => false
           } = waiting

    agreed = call(c.owner, :post, c.caller_base <> "/services/#{c.service}", @shown)

    assert json_response(agreed, 200) == %{
             "service" => c.service,
             "application" => c.caller,
             "environment" => c.target.name,
             "application_agreed" => true
           }

    assert %{"requests" => [%{"application_side" => "agreed", "holds" => true} = held]} =
             c.administrator |> call(:get, c.service_base <> "/services") |> json_response(200)

    assert held["application_by"] == c.owner.email

    withdrawn = call(c.owner, :delete, c.caller_base <> "/services/#{c.service}")
    assert %{"application_agreed" => false} = json_response(withdrawn, 200)

    assert outcomes("service.agree_application") == [{:allowed, nil}]
    assert outcomes("service.withdraw_application") == [{:allowed, nil}]
  end

  test "the application's side is refused with its reason", c do
    # No service agreement given yet.
    assert %{"error" => "not_found"} =
             c.owner
             |> call(:post, c.caller_base <> "/services/#{c.service}", @shown)
             |> json_response(404)

    call(c.administrator, :post, c.service_base <> "/callers/#{c.caller}")
    stranger = person_fixture()
    bind_role(stranger, "ehos.member")

    assert %{"error" => "forbidden", "message" => message} =
             stranger
             |> call(:post, c.caller_base <> "/services/#{c.service}", @shown)
             |> json_response(403)

    assert message =~ "ehos.release.approve for #{c.caller}"

    # Hosts that are not those in force, or none given, agree to nothing.
    assert %{"error" => "hosts_changed"} =
             c.owner
             |> call(:post, c.caller_base <> "/services/#{c.service}", %{"hosts" => []})
             |> json_response(409)

    assert %{"error" => "hosts_changed"} =
             c.owner
             |> call(:post, c.caller_base <> "/services/#{c.service}")
             |> json_response(409)

    assert outcomes("service.agree_application") == [
             {:refused, "not_found"},
             {:refused, "forbidden"},
             {:refused, "hosts_changed"},
             {:refused, "hosts_changed"}
           ]
  end

  test "the deployments of an application give the hosts it reaches through a service", c do
    assert %{"services_hosts" => [%{"service" => service, "hosts" => hosts}]} =
             c.administrator
             |> call(:get, c.caller_base <> "/deployments")
             |> json_response(200)

    assert {service, hosts} == {c.service, ["api.office.example.org:443"]}
  end
end
