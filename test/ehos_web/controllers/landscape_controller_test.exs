defmodule EhosWeb.LandscapeControllerTest do
  # D-123, #791: GET /api/v1/environments/:name/landscape answers an environment's landscape for
  # what the caller may see there, as Ehos.Deployments.landscape_of_environment/2 reads it.
  # #768: it makes many applications, ledger and billing among them, which other async tests
  # make too, and making one name at once deadlocks now and then; run alone, it adds to nobody's.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Repo

  @moduletag evidence: "D-123"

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
        File.read!(@v2),
        documents: [ledger_graph(), ledger_graph_of_version(2)]
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])
    %{administrator: administrator, target: target, deployment: deployment}
  end

  defp landscape(conn, person, name) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> get("/api/v1/environments/#{name}/landscape")
  end

  # D-41: the events of a publisher the caller may see, with who reads them.
  @tag evidence: "D-41"
  test "answers the events in force, their fields and their readers", c do
    eventful =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2("issuer")
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [
        %{"name" => "issuer.issued.v1", "fields" => [%{"name" => "id", "type" => "id"}]}
      ])

    reader =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2("reader")
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["needs", "subscribes"], [
        %{"name" => "issuer.issued.v1", "consumers" => ["reader.books:inbox:issued"]}
      ])

    for manifest <- [eventful, reader] do
      {:ok, deployment} =
        Deployments.deploy(
          Scope.for_person(c.administrator),
          c.target,
          @image,
          Jason.encode!(manifest)
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])
    end

    assert json_response(landscape(c.conn, c.administrator, c.target.name), 200)["events"] == [
             %{
               "application" => "issuer",
               "publications" => [
                 %{
                   "name" => "issuer.issued.v1",
                   "state" => "in_force",
                   "fields" => ["id: id"],
                   "idempotent_on" => [],
                   "readers" => [%{"application" => "reader", "state" => "granted"}],
                   "hidden_readers" => 0
                 }
               ]
             },
             # Declared by ledger's documents alone, from the setup.
             %{
               "application" => "ledger",
               "publications" => [
                 %{
                   "name" => "ledger.month.booked.v1",
                   "state" => "declared",
                   "fields" => nil,
                   "idempotent_on" => nil,
                   "readers" => [],
                   "hidden_readers" => 0
                 }
               ]
             }
           ]
  end

  test "answers the landscape and what is said beside it", c do
    conn = landscape(c.conn, c.administrator, c.target.name)

    assert %{
             "environment" => environment,
             "landscape" => %{"kind" => "landscape", "nodes" => %{"domain" => [domain]}},
             "beside" => %{
               "no_active_deployment" => [],
               "no_documents" => [],
               "unread_versions" => [%{"application" => "ledger", "versions" => [2]}],
               "hidden_applications" => 0,
               "quiet_domains" => []
             }
           } = json_response(conn, 200)

    assert environment == c.target.name
    assert domain["application"] == "ledger"
    # D-134 (#890): the deployment each box is drawn from, whose documents can be read.
    assert json_response(conn, 200)["deployments"] == %{"ledger" => c.deployment.id}
  end

  test "answers a domain that publishes and subscribes to nothing in the picture, and no quiet domain",
       c do
    quiet = environment_fixture()
    default_binding_fixture(quiet, resource_fixture(serves: :non_production))
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("lending")

    {:ok, deployment} =
      Deployments.deploy(
        Scope.for_person(c.administrator),
        quiet,
        @image,
        Jason.encode!(manifest),
        documents: [graph_fixture("lending")]
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])

    # #900: its box is in the picture; quiet_domains stays, empty, for ehosctl 0.23.0 and earlier.
    assert %{
             "landscape" => %{"nodes" => %{"domain" => [%{"application" => "lending"}]}},
             "beside" => %{"quiet_domains" => []}
           } = json_response(landscape(c.conn, c.administrator, quiet.name), 200)
  end

  test "answers an empty picture where the caller may see applications, none deployed", c do
    empty = environment_fixture()
    conn = landscape(c.conn, c.administrator, empty.name)

    assert %{
             "landscape" => %{"nodes" => %{"domain" => []}},
             "deployments" => deployments,
             "beside" => beside
           } = json_response(conn, 200)

    assert deployments == %{}

    assert {0, lists} = Map.pop(beside, "hidden_applications")
    assert Enum.all?(Map.values(lists), &(&1 == []))
  end

  # D-137: how many applications running there the caller may not see, and none of their names.
  test "answers how many applications there it leaves out for the caller, and names none", c do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("lending")

    {:ok, lending} =
      Deployments.deploy(
        Scope.for_person(c.administrator),
        c.target,
        @image,
        Jason.encode!(manifest),
        documents: [graph_fixture("lending")]
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^lending.id), set: [state: :active])

    reader = person_fixture()

    bind_role(
      reader,
      "ehos.application_administrator",
      {:application, c.deployment.application_id}
    )

    conn = landscape(c.conn, reader, c.target.name)

    assert %{"beside" => %{"hidden_applications" => 1}} = json_response(conn, 200)
    refute response(conn, 200) =~ "lending"
  end

  # D-137 adds no name beyond the one D-123 lets through: a hidden publisher is counted, and named
  # only in the name a visible application subscribes to, never beside the picture.
  test "counts a hidden publisher a visible application subscribes to, and names it only there",
       c do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("billing")

    {:ok, billing} =
      Deployments.deploy(
        Scope.for_person(c.administrator),
        c.target,
        @image,
        Jason.encode!(manifest),
        documents: [graph_fixture("billing")]
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^billing.id), set: [state: :active])

    reader = person_fixture()

    bind_role(
      reader,
      "ehos.application_administrator",
      {:application, c.deployment.application_id}
    )

    assert %{"beside" => beside, "landscape" => landscape, "deployments" => deployments} =
             json_response(landscape(c.conn, reader, c.target.name), 200)

    assert beside["hidden_applications"] == 1
    refute Jason.encode!(beside) =~ "billing"
    refute Map.has_key?(deployments, "billing")

    assert Jason.encode!(landscape) =~ "billing.invoice.issued.v1"

    refute landscape
           |> Jason.encode!()
           |> String.replace("billing.invoice.issued.v1", "")
           |> String.contains?("billing")
  end

  # #791's review: an empty picture and a 404 told anyone which names were environments.
  test "is 403, recorded, to someone who may see no application there, named or not", c do
    stranger = person_fixture()

    for name <- [c.target.name, "no-such-environment"] do
      # The landscape page's sentence, for a name that is none as for one that is.
      assert json_response(landscape(c.conn, stranger, name), 403) == %{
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

  # #791's review: a reader bound on one application tells another's ephemeral environment from a
  # name that is none no better than a stranger does.
  test "is 403 alike, to a reader bound on one application, for another's ephemeral one", c do
    ledger = Repo.one!(from a in Application, where: a.name == "ledger")

    {:ok, template} =
      Templates.create(Scope.for_person(c.administrator), %{
        "name" => "sandbox-#{System.unique_integer([:positive])}"
      })

    theirs = environment_fixture()

    Repo.update_all(from(e in Environment, where: e.id == ^theirs.id),
      set: [
        application_id: ledger.id,
        template_id: template.id,
        expires_at: DateTime.add(DateTime.utc_now(), 3600)
      ]
    )

    {:ok, other, :created} =
      Applications.submit_manifest(
        Scope.for_person(c.administrator),
        @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("other") |> Jason.encode!()
      )

    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, other.application_id})

    answers =
      for name <- [theirs.name, "no-such-environment"],
          do: json_response(landscape(c.conn, reader, name), 403)

    assert [%{"error" => "forbidden"}, %{"error" => "forbidden"}] = answers
  end

  test "is 404 for a name no environment has, to someone who may read at the whole platform", c do
    conn = landscape(c.conn, c.administrator, "no-such-environment")

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" => "EHOS has no environment named no-such-environment. Check the name."
           }
  end

  test "is 401 without a credential", c do
    conn = get(c.conn, "/api/v1/environments/#{c.target.name}/landscape")

    assert json_response(conn, 401) == %{
             "error" => "missing",
             "message" => "You are not signed in. Run `ehosctl login`."
           }
  end

  # ehos-tools#546: the environments whose landscape the caller may read, as the console's
  # landscape page offers them, for `ehosctl landscape` to list.
  describe "GET /api/v1/landscape/environments" do
    defp environments(conn, person) do
      {:ok, %{token: token}} = ehos_credential(person)

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> get("/api/v1/landscape/environments")
    end

    test "lists the environments whose landscape the caller may read, by name", c do
      listed = json_response(environments(c.conn, c.administrator), 200)["environments"]
      names = for e <- listed, do: e["name"]

      assert c.target.name in names
      assert names == Enum.sort(names)
      assert Enum.all?(listed, &match?(%{"name" => _, "type" => _}, &1))
    end

    test "leaves out another application's ephemeral environment for a reader bound on one", c do
      ledger = Repo.one!(from a in Application, where: a.name == "ledger")

      {:ok, template} =
        Templates.create(Scope.for_person(c.administrator), %{
          "name" => "sandbox-#{System.unique_integer([:positive])}"
        })

      theirs = environment_fixture()

      Repo.update_all(from(e in Environment, where: e.id == ^theirs.id),
        set: [
          application_id: ledger.id,
          template_id: template.id,
          expires_at: DateTime.add(DateTime.utc_now(), 3600)
        ]
      )

      {:ok, other, :created} =
        Applications.submit_manifest(
          Scope.for_person(c.administrator),
          @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("other") |> Jason.encode!()
        )

      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, other.application_id})

      names =
        for e <- json_response(environments(c.conn, reader), 200)["environments"], do: e["name"]

      assert c.target.name in names
      refute theirs.name in names
    end

    test "is 403, recorded as the caller's, to someone who may read no landscape anywhere", c do
      stranger = person_fixture()

      assert json_response(environments(c.conn, stranger), 403) == %{
               "error" => "forbidden",
               "message" => EhosWeb.LandscapeLive.refusal(:none, nil)
             }

      assert [_refused] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "deployment.read" and e.outcome == :refused and
                       e.actor_id == ^stranger.id
               )
    end

    test "is an empty list, recorded nowhere, to one whose grant is only where no environment is",
         c do
      gone = environment_fixture()
      ledger = Repo.one!(from a in Application, where: a.name == "ledger")
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, ledger.id, gone.id})

      Repo.update_all(from(e in Environment, where: e.id == ^gone.id),
        set: [removed_at: DateTime.utc_now()]
      )

      # Issuing the reader's credential is recorded; reading the list is not.
      reads = fn ->
        Repo.aggregate(from(e in Event, where: e.action == "deployment.read"), :count)
      end

      before = reads.()
      assert json_response(environments(c.conn, reader), 200) == %{"environments" => []}
      assert reads.() == before
    end

    test "is 401 without a credential", c do
      conn = get(c.conn, "/api/v1/landscape/environments")

      assert json_response(conn, 401) == %{
               "error" => "missing",
               "message" => "You are not signed in. Run `ehosctl login`."
             }
    end
  end
end
