defmodule EhosWeb.DeploymentGraphControllerTest do
  # D-134, #890: GET /api/v1/applications/:name/deployments/:id/graph lists what a deployment
  # carried of its graph documents, and …/graph/:kind/:ref answers one, for whoever may see the
  # application there; anyone else, and a deployment or document that is none, get the same 404.
  # It makes ledger and billing, which other async tests make too (#768).
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Repo

  @moduletag evidence: "D-134"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_deploy()

    c = %{administrator: administrator, admin: admin, target: target}

    ledger =
      deploy(c, "ledger", [ledger_graph(), ledger_contract_graph("ledger.bookkeeping")], :active)

    billing = deploy(c, "billing", [graph_fixture("billing")], :active)
    Map.merge(c, %{ledger: ledger, billing: billing})
  end

  defp deploy(c, name, documents, state) do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)

    {:ok, deployment} =
      Deployments.deploy(c.admin, c.target, @image, Jason.encode!(manifest), documents: documents)

    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: state])
    Repo.reload!(deployment)
  end

  defp get_as(conn, person, path) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> get(path)
  end

  test "lists what a deployment carried, the domains first", c do
    conn =
      get_as(
        c.conn,
        c.administrator,
        "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph"
      )

    assert json_response(conn, 200) == %{
             "application" => "ledger",
             "environment" => c.target.name,
             "deployment" => c.ledger.id,
             "state" => "active",
             "later_active" => nil,
             "documents" => [
               %{
                 "kind" => "domain",
                 "name" => nil,
                 "domain" => "ledger",
                 "module" => "Ledger.Domain"
               },
               %{
                 "kind" => "contract",
                 "name" => "ledger.bookkeeping",
                 "domain" => "ledger",
                 "module" => "Ledger.Domain"
               }
             ]
           }
  end

  test "names a later active deployment", c do
    later = deploy(c, "ledger", [ledger_graph()], :active)

    conn =
      get_as(
        c.conn,
        c.administrator,
        "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph"
      )

    assert json_response(conn, 200)["later_active"] == later.id
  end

  test "answers one document, named as the explorer's loader names it", c do
    base = "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph"

    assert %{"kind" => "domain", "name" => "ledger"} =
             c.conn
             |> get_as(c.administrator, base <> "/domain/Ledger.Domain")
             |> json_response(200)

    assert %{"kind" => "contract", "contract" => "ledger.bookkeeping"} =
             c.conn
             |> get_as(c.administrator, base <> "/contract/ledger.bookkeeping")
             |> json_response(200)
  end

  test "is 404 alike for what is none and what the caller may not see", c do
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, c.billing.application_id})

    base = "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph"

    for {person, path} <- [
          # Seen by the caller, but not carried, or of no kind, or another application's.
          {c.administrator, base <> "/contract/ledger.chart_of_accounts"},
          {c.administrator, base <> "/domain/Billing.Domain"},
          {c.administrator, base <> "/unit/ledger.bookkeeping"},
          {c.administrator, "/api/v1/applications/billing/deployments/#{c.ledger.id}/graph"},
          {c.administrator,
           "/api/v1/applications/ledger/deployments/#{Ecto.UUID.generate()}/graph"},
          {c.administrator, "/api/v1/applications/ledger/deployments/not-an-id/graph"},
          # Not seen by the caller.
          {reader, base},
          {reader, base <> "/domain/Ledger.Domain"}
        ] do
      assert %{"error" => "not_found"} = c.conn |> get_as(person, path) |> json_response(404),
             path
    end

    # What is none tells nothing to record; a deployment the reader may not see is recorded as a
    # refused read, with what they gave, as a read of deployments is.
    refused = Repo.all(from e in Event, where: e.outcome == :refused, order_by: e.occurred_at)
    assert length(refused) == 2
    assert Enum.all?(refused, &(&1.action == "deployment.read"))
    assert hd(refused).details["deployment"] == c.ledger.id
  end

  test "answers a document as EHOS keeps it, JSON", c do
    conn =
      get_as(
        c.conn,
        c.administrator,
        "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph/domain/Ledger.Domain"
      )

    assert ["application/json" <> _] = get_resp_header(conn, "content-type")
    assert Jason.decode!(conn.resp_body) == Jason.decode!(ledger_graph())
  end

  test "is 404 for a deployment in an environment that was removed", c do
    Repo.update_all(
      from(e in Ehos.Environments.Environment, where: e.id == ^c.target.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    conn =
      get_as(
        c.conn,
        c.administrator,
        "/api/v1/applications/ledger/deployments/#{c.ledger.id}/graph"
      )

    assert json_response(conn, 404)
  end

  defp mock_deploy do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)
  end
end
