defmodule EhosWeb.DeploymentControllerTest do
  # D-52, D-53: POST /api/v1/deployments deploys an image by digest with its manifest, as the console
  # does, for a caller with an ehos credential, and answers each refusal with its own status.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Repo

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    %{administrator: administrator, production: production}
  end

  defp credential(person) do
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)
    token
  end

  defp deploy(conn, person, query, document \\ File.read!(@v2)) do
    conn
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("content-type", "application/json")
    |> post("/api/v1/deployments?" <> URI.encode_query(query), document)
  end

  defp cluster_takes_it do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)
  end

  defp refusals do
    Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)
  end

  test "deploys the image, and answers with the deployment and its digests", c do
    cluster_takes_it()

    conn = deploy(c.conn, c.administrator, %{environment: c.production.name, image: @image})

    assert %{
             "deployment" => _id,
             "image" => @image,
             "digest" => "sha256:" <> _,
             "authority_digest" => "sha256:" <> _,
             "state" => "activating"
           } = json_response(conn, 201)

    assert [%Event{via: :api}] =
             Repo.all(from e in Event, where: e.action == "deployment.deploy")
  end

  test "is 403 for a caller who may not deploy there, and records it", c do
    conn = deploy(c.conn, person_fixture(), %{environment: c.production.name, image: @image})

    assert json_response(conn, 403) == %{
             "error" => "forbidden",
             "message" =>
               "Deploying this application to #{c.production.name} needs " <>
                 "ehos.application.deploy for it there, and ehos.application.register as well " <>
                 "for a manifest that puts another authority in force."
           }

    assert [_] = refusals()
  end

  test "is 404 for an environment of no name EHOS has, and 422 without the parameters", c do
    conn = deploy(c.conn, c.administrator, %{environment: "nowhere", image: @image})

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" => "There is no environment of that name."
           }

    conn = deploy(build_conn(), c.administrator, %{image: @image})

    assert %{"error" => "invalid", "message" => "A deployment needs the parameters" <> _} =
             json_response(conn, 422)
  end

  test "is 422 for an image by tag, or a manifest refused, with its reasons", c do
    by_tag = deploy(c.conn, c.administrator, %{environment: c.production.name, image: "x:1"})

    assert %{"error" => "invalid_image", "message" => "Name the image by digest: " <> _} =
             json_response(by_tag, 422)

    refused =
      deploy(build_conn(), c.administrator, %{environment: c.production.name, image: @image}, "{")

    assert %{
             "error" => "invalid",
             "message" => "The deployment was refused: the manifest is refused.",
             "reasons" => [_ | _]
           } = json_response(refused, 422)
  end

  @tag evidence: "FM-28"
  test "is 409 when the environment cannot bind what the manifest needs", c do
    staging = environment_fixture()

    conn = deploy(c.conn, c.administrator, %{environment: staging.name, image: @image})

    assert json_response(conn, 409) == %{
             "error" => "unbound",
             "message" =>
               "The deployment was refused: the environment cannot bind what the manifest needs; " <>
                 "its preview says why."
           }

    assert [%Event{reason: "unbound"}] = refusals()
  end

  test "is 413 too_large for a body larger than a manifest may be", c do
    too_large = String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)

    conn =
      deploy(c.conn, c.administrator, %{environment: c.production.name, image: @image}, too_large)

    assert %{"error" => "too_large", "message" => "The document is larger than " <> _} =
             json_response(conn, 413)

    assert refusals() == []
  end

  test "is 502 when the cluster does not take the objects", c do
    ClusterMock
    |> stub(:apply_application, fn _name -> {:error, :timeout} end)

    conn = deploy(c.conn, c.administrator, %{environment: c.production.name, image: @image})

    assert %{
             "error" => "cluster_refused",
             "message" =>
               "The deployment was decided, but the cluster did not take its objects" <> _,
             "deployment" => _id,
             "state" => "failed",
             "failure" => "the Kubernetes API did not answer in time"
           } = json_response(conn, 502)
  end

  describe "POST /api/v1/deployments/preview (P-4, #373)" do
    defp preview(conn, person, query, document \\ File.read!(@v2)) do
      conn
      |> put_req_header("authorization", "Bearer #{credential(person)}")
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/deployments/preview?" <> URI.encode_query(query), document)
    end

    defp preview_refusals do
      Repo.all(from e in Event, where: e.action == "deployment.preview" and e.outcome == :refused)
    end

    test "answers what deploying the manifest would do, as the deploy page shows it, and writes nothing",
         c do
      conn = preview(c.conn, c.administrator, %{environment: c.production.name})

      assert %{
               "application" => application,
               "known" => false,
               "environment" => environment,
               "digest" => "sha256:" <> _,
               "authority_digest" => "sha256:" <> _,
               "in_force" => nil,
               "authority" => "changed",
               "diff" => %{"roles_grown" => %{}, "roles_shrunk" => %{}},
               "described" => %{"capabilities" => %{}},
               "register" => %{"needed" => true, "held" => true},
               "needs" => needs,
               "refusals" => []
             } = json_response(conn, 200)

      assert environment == c.production.name
      assert Enum.all?(needs, &match?(%{"need" => _, "engine" => _, "bound" => _}, &1))
      assert Repo.aggregate(Ehos.Deployments.Deployment, :count) == 0
      assert Ehos.Applications.get_application_by_name(application) == nil
    end

    test "says why the deployment would be refused, with each need it cannot bind", c do
      staging = environment_fixture()

      conn = preview(c.conn, c.administrator, %{environment: staging.name})

      assert %{"refusals" => [_ | _], "needs" => needs} = json_response(conn, 200)
      assert Enum.any?(needs, &match?(%{"refused" => _}, &1))
    end

    # Two refusals: one who may deploy nothing that reaches the environment, before the manifest
    # is read; and one who may deploy another application, for this one's, with its digest.
    test "is refused and recorded as the deploy page refuses and records the same preview", c do
      for caller <- [person_fixture(), platform_viewer_fixture()] do
        refused_alike(c, caller)
      end
    end

    defp refused_alike(c, stranger) do
      document = File.read!(@v2)
      before = preview_refusals()

      assert {:error, :forbidden} =
               Ehos.Deployments.preview(Scope.for_person(stranger), c.production, document)

      [console] = preview_refusals() -- before

      conn = preview(build_conn(), stranger, %{environment: c.production.name}, document)

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" =>
                 "Deploying this application to #{c.production.name} needs " <>
                   "ehos.application.deploy for it there, and ehos.application.register as well " <>
                   "for a manifest that puts another authority in force."
             }

      [api] = preview_refusals() -- [console | before]
      assert api.via == :api

      # `via` is the surface itself, and differs by design.
      kept = [
        :actor_id,
        :action,
        :capability,
        :outcome,
        :reason,
        :application_id,
        :environment_id,
        :subject_id,
        :details
      ]

      assert Map.take(api, kept) == Map.take(console, kept)
    end

    test "is 404 for a name no environment has, and 422 without one or for a manifest refused",
         c do
      conn = preview(c.conn, c.administrator, %{environment: "nowhere"})
      assert %{"error" => "not_found"} = json_response(conn, 404)

      conn = preview(build_conn(), c.administrator, %{})

      assert %{"error" => "invalid", "message" => "A deployment's preview needs" <> _} =
               json_response(conn, 422)

      conn = preview(build_conn(), c.administrator, %{environment: c.production.name}, "{")

      assert %{
               "error" => "invalid",
               "message" => "The manifest is refused" <> _,
               "reasons" => [_ | _]
             } =
               json_response(conn, 422)

      # None of these is a decision: the manifest is refused before anything is decided.
      assert preview_refusals() == []
    end
  end
end
