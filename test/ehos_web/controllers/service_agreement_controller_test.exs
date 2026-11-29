defmodule EhosWeb.ServiceAgreementControllerTest do
  # D-175: service agreements through EHOS's API, listed from either side and given and withdrawn
  # by a person who may deploy the utility service there, decided and recorded as the console's.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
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

    %{
      administrator: administrator,
      target: target,
      service: service,
      caller: caller,
      base: "/api/v1/applications/#{service}/environments/#{target.name}"
    }
  end

  defp service_manifest(name) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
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

  defp call(person, method, path) do
    {:ok, %{token: token}} = ehos_credential(person)

    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> dispatch(@endpoint, method, path)
  end

  defp outcomes(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          order_by: e.occurred_at,
          select: {e.outcome, e.reason}
      )

  test "a service agreement is given, listed from both sides, and withdrawn", c do
    agreed = call(c.administrator, :post, c.base <> "/callers/#{c.caller}")

    assert json_response(agreed, 200) == %{
             "service" => c.service,
             "application" => c.caller,
             "environment" => c.target.name,
             "agreed" => true
           }

    assert %{"kind" => "service", "requests" => [from_service]} =
             c.administrator |> call(:get, c.base <> "/services") |> json_response(200)

    caller_path = "/api/v1/applications/#{c.caller}/environments/#{c.target.name}/services"

    assert %{"kind" => "application", "requests" => [from_caller]} =
             c.administrator |> call(:get, caller_path) |> json_response(200)

    assert from_service == from_caller

    assert %{
             "service" => service,
             "application" => caller,
             "asks" => true,
             "deployed" => true,
             "agreed" => true,
             "holds" => true,
             "variable" => variable
           } = from_service

    assert {service, caller} == {c.service, c.caller}

    assert variable ==
             "EHOS_SERVICE_" <> String.replace(String.upcase(c.service), "-", "_") <> "_URL"

    withdrawn = call(c.administrator, :delete, c.base <> "/callers/#{c.caller}")
    assert %{"agreed" => false} = json_response(withdrawn, 200)

    assert %{"requests" => [%{"agreed" => false, "holds" => false}]} =
             c.administrator |> call(:get, c.base <> "/services") |> json_response(200)

    assert outcomes("service.agree") == [{:allowed, nil}]
    assert outcomes("service.withdraw") == [{:allowed, nil}]
  end

  test "a person who may not deploy the service there is refused, and the refusal recorded", c do
    stranger = person_fixture()

    assert %{"error" => "forbidden", "message" => message} =
             stranger |> call(:post, c.base <> "/callers/#{c.caller}") |> json_response(403)

    assert message =~ "ehos.application.deploy for #{c.service}"

    # The refusal of a listing names each capability that admits it, in one sentence for a utility
    # service, an application and a name that is none, so it does not tell which one it is.
    for name <- [c.service, c.caller, "nothing"] do
      assert %{"error" => "forbidden", "message" => listing} =
               stranger
               |> call(
                 :get,
                 "/api/v1/applications/#{name}/environments/#{c.target.name}/services"
               )
               |> json_response(403)

      assert listing ==
               "Reading the service agreements of #{name} in #{c.target.name} needs " <>
                 "ehos.application.deploy or ehos.application.register for it there, or " <>
                 "ehos.release.approve for it there if it is not a utility service."
    end

    assert outcomes("service.agree") == [{:refused, "forbidden"}]
  end

  test "an application that does not ask is refused as not requested, and one that is none as not found",
       c do
    other = c.caller <> "-other"

    silent =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(other)
      |> Map.merge(%{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})
      |> Map.put("needs", %{})
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(Scope.for_person(c.administrator), c.target, @image, silent)

    assert %{"error" => "not_requested", "message" => message} =
             c.administrator |> call(:post, c.base <> "/callers/#{other}") |> json_response(409)

    assert message =~ "No deployment of #{other} in #{c.target.name} asks to call #{c.service}"

    # #1612: a caller that is no application is refused the same way, so the answer does not tell
    # whether an application of that name exists.
    assert %{"error" => "not_requested", "message" => nothing} =
             c.administrator |> call(:post, c.base <> "/callers/nothing") |> json_response(409)

    assert nothing =~ "No deployment of nothing in #{c.target.name} asks to call #{c.service}"

    assert outcomes("service.agree") == [{:refused, "not_requested"}, {:refused, "not_requested"}]
  end

  test "a withdrawal of a service agreement never given is not found", c do
    assert %{"error" => "not_found"} =
             c.administrator
             |> call(:delete, c.base <> "/callers/#{c.caller}")
             |> json_response(404)
  end

  test "an application or environment that is none is not found to a person who may deploy", c do
    assert %{"error" => "not_found"} =
             c.administrator
             |> call(:get, "/api/v1/applications/nothing/environments/#{c.target.name}/services")
             |> json_response(404)
  end
end
