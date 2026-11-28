defmodule EhosWeb.EventsControllerTest do
  # D-41, #1918: GET /api/v1/environments/:name/events answers the integration events in force in
  # an environment, for the applications the caller may see there, and refuses as the landscape
  # does. It makes ledger and lending, as other async tests do, so it runs alone (#768).
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Repo

  @moduletag evidence: "D-41"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    {:ok, deployment} =
      Deployments.deploy(
        Scope.for_person(administrator),
        target,
        @image,
        Jason.encode!(eventful("ledger"))
      )

    %{administrator: administrator, target: target, deployment: deployment}
  end

  # The ledger's offers in an ehos.manifest/v10 that publishes an entry recorded and takes billing's
  # invoices issued, under `name`.
  defp eventful(name) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("schema", "ehos.manifest/v10")
    |> put_in(["offers", "publishes"], [
      %{
        "name" => "#{name}.entry_recorded.v1",
        "fields" => [%{"name" => "entry_id", "type" => "id"}],
        "idempotent_on" => ["entry_id"]
      }
    ])
    |> put_in(["needs", "subscribes"], [
      %{"name" => "billing.invoice_issued.v1", "consumers" => ["#{name}.books:inbox:issued"]}
    ])
  end

  defp events(conn, person, name) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> get("/api/v1/environments/#{name}/events")
  end

  test "answers the events each application's version in force publishes and subscribes to", c do
    assert json_response(events(c.conn, c.administrator, c.target.name), 200) == %{
             "environment" => c.target.name,
             "applications" => [
               %{
                 "name" => "ledger",
                 "publishes" => [
                   %{
                     "name" => "ledger.entry_recorded.v1",
                     "fields" => ["entry_id: id"],
                     "idempotent_on" => ["entry_id"]
                   }
                 ],
                 "subscribes" => ["billing.invoice_issued.v1"]
               }
             ]
           }
  end

  # D-98: a reader bound on ledger in this environment alone sees ledger's events here, not those of
  # lending beside it, and is refused in another environment.
  test "answers only the applications the caller may see there, and nothing elsewhere", c do
    {:ok, _lending} =
      Deployments.deploy(
        Scope.for_person(c.administrator),
        c.target,
        @image,
        Jason.encode!(eventful("lending"))
      )

    elsewhere = environment_fixture()
    reader = person_fixture()

    bind_role(
      reader,
      "ehos.application_administrator",
      {:application, c.deployment.application_id, c.target.id}
    )

    assert json_response(events(c.conn, reader, c.target.name), 200) == %{
             "environment" => c.target.name,
             "applications" => [
               %{
                 "name" => "ledger",
                 "publishes" => [
                   %{
                     "name" => "ledger.entry_recorded.v1",
                     "fields" => ["entry_id: id"],
                     "idempotent_on" => ["entry_id"]
                   }
                 ],
                 "subscribes" => ["billing.invoice_issued.v1"]
               }
             ]
           }

    assert json_response(events(c.conn, reader, elsewhere.name), 403)["error"] == "forbidden"
  end

  test "is 403, recorded, to someone who may see no application there, named or not", c do
    stranger = person_fixture()

    for name <- [c.target.name, "no-such-environment"] do
      assert json_response(events(c.conn, stranger, name), 403) == %{
               "error" => "forbidden",
               "message" => EhosWeb.LandscapeLive.refusal(:forbidden, name)
             }
    end

    refused =
      Repo.all(
        from e in Event,
          where: e.action == "deployment.read" and e.outcome == :refused,
          select: e.details["environment"]
      )

    assert Enum.sort(refused) == Enum.sort([c.target.name, "no-such-environment"])
  end

  test "is 404 for a name no environment has, to someone who may read at the whole platform", c do
    assert json_response(events(c.conn, c.administrator, "no-such-environment"), 404) == %{
             "error" => "not_found",
             "message" => "EHOS has no environment named no-such-environment. Check the name."
           }
  end
end
