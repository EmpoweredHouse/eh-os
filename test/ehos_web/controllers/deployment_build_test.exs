defmodule EhosWeb.DeploymentBuildTest do
  # D-146 (#1037): POST /api/v1/deployments names a build in place of the image, the manifest and
  # the graph documents: by its id, within the application named; by a commit; or the newest of a
  # ref. A commit and `latest` resolve only among the builds GitHub's token named, to the highest
  # run and then attempt. The deployment is decided as one from the same files, and keeps its build.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Builds.Build
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Landscape
  alias Ehos.Repo

  @moduletag evidence: "D-146"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @built "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @commit String.duplicate("c", 40)

  setup :verify_on_exit!

  setup do
    mock_deploy()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    %{administrator: administrator, application: application, target: target}
  end

  # A build of ledger, kept as `Ehos.Builds.register/4` keeps one, with ledger's domain document; a
  # pipeline's when `token` names its run.
  defp build!(c, token, opts \\ []) do
    build =
      Repo.insert!(
        struct(
          Build,
          Map.merge(
            %{
              application_id: Keyword.get(opts, :application_id, c.application.id),
              image: Keyword.get(opts, :image, @built),
              image_digest: "sha256:" <> String.duplicate("b", 64),
              manifest: File.read!(@v2),
              manifest_digest: "sha256:" <> String.duplicate("d", 64),
              bundle_digest: String.duplicate("e", 64),
              graph_skipped_versions: [2],
              stated: Keyword.get(opts, :stated, %{}),
              registered_by_id: c.administrator.id,
              registered_at: DateTime.utc_now()
            },
            token
          )
        )
      )

    {:ok, set} = Landscape.read("ledger", [ledger_graph()])
    :ok = Landscape.keep_for_build(build.id, build.application_id, set)
    build
  end

  defp run(run_id, attempt \\ 1, changes \\ %{}) do
    Map.merge(
      %{
        repository_id: 7,
        repository: "EmpoweredHouse/ledger",
        ref: "refs/heads/main",
        commit: @commit,
        event: "push",
        run_id: run_id,
        run_attempt: attempt
      },
      changes
    )
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp deploy(person, query, body \\ "") do
    build_conn()
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("content-type", "application/json")
    |> post("/api/v1/deployments?" <> URI.encode_query(query), body)
  end

  defp by_build(c, build, extra \\ %{}),
    do:
      deploy(
        c.administrator,
        Map.merge(%{environment: c.target.name, application: "ledger", build: build}, extra)
      )

  defp refusals do
    Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)
  end

  test "deploys a build by id, decided as one from the same files, and keeps it", c do
    build = build!(c, run(41))

    assert %{"deployment" => id, "build" => build_id, "image" => @built, "source" => source} =
             c |> by_build(build.id) |> json_response(201)

    assert build_id == build.id

    assert source == %{
             "kind" => "github_run",
             "repository" => "EmpoweredHouse/ledger",
             "ref" => "refs/heads/main",
             "commit" => @commit,
             "event" => "push",
             "run_id" => 41,
             "run_attempt" => 1
           }

    built = Repo.get!(Deployment, id)
    assert built.build_id == build.id
    assert built.graph_skipped_versions == [2]
    assert [%{domain: "ledger"}] = Landscape.documents(built)

    # The same image, manifest and documents deployed as files.
    body =
      Enum.map_join([{"manifest", File.read!(@v2)}, {"graph", ledger_graph()}], fn {name, bytes} ->
        "--b\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n\r\n#{bytes}\r\n"
      end) <> "--b--\r\n"

    %{"deployment" => from_files} =
      build_conn()
      |> put_req_header("authorization", "Bearer #{credential(c.administrator)}")
      |> put_req_header("content-type", "multipart/form-data; boundary=b")
      |> post(
        "/api/v1/deployments?" <> URI.encode_query(%{environment: c.target.name, image: @built}),
        body
      )
      |> json_response(201)

    files = Repo.get!(Deployment, from_files)

    for field <- [:image_digest, :manifest_digest, :authority_digest, :names, :object],
        do: assert(Map.get(built, field) == Map.get(files, field))

    assert Map.delete(built.spec, "deployment") == Map.delete(files.spec, "deployment")
    assert Landscape.documents(built) == Landscape.documents(files)

    assert [%Event{details: %{"build_id" => ^build_id}}] =
             Repo.all(
               from e in Event,
                 where: e.action == "deployment.deploy" and e.outcome == :allowed,
                 where: fragment("?->>'build_id' IS NOT NULL", e.details)
             )
  end

  # The tests run as the tables' owner; the governance plane runs as the runtime role, which may
  # lock no row of a build, and keeps the build and its documents by advisory locks.
  test "deploys a build as the runtime role", c do
    build = build!(c, run(41))
    credential = credential(c.administrator)
    Repo.query!("SET LOCAL ROLE ehos_app")

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{credential}")
      |> post(
        "/api/v1/deployments?" <>
          URI.encode_query(%{environment: c.target.name, application: "ledger", build: build.id})
      )

    assert %{"build" => id} = json_response(conn, 201)
    assert id == build.id
  end

  test "is refused where a deployment of the same files would be", c do
    build = build!(c, run(41))
    unbindable = environment_fixture()

    assert c.administrator
           |> deploy(%{environment: unbindable.name, application: "ledger", build: build.id})
           |> json_response(409) == %{
             "error" => "unbound",
             "message" =>
               "EHOS refused the deployment: the environment cannot bind what the manifest needs; its preview says why."
           }

    production = environment_fixture(%{type: "production"})

    assert c.administrator
           |> deploy(%{environment: production.name, application: "ledger", build: build.id})
           |> json_response(409) == %{
             "error" => "promotion_required",
             "message" =>
               "EHOS refused the deployment: production is reached only by promoting a candidate tried in an ephemeral environment."
           }

    refute Repo.exists?(from d in Deployment, where: d.build_id == ^build.id)
  end

  test "names a person's build by the commit and ref they stated, as theirs", c do
    build = build!(c, %{}, stated: %{"commit" => @commit, "ref" => "refs/heads/main"})

    assert %{"source" => source} = c |> by_build(build.id) |> json_response(201)

    assert source == %{
             "kind" => "stated",
             "commit" => @commit,
             "ref" => "refs/heads/main",
             "stated_by" => c.administrator.email
           }
  end

  test "finds no build of another application by its id, and records the refusal", c do
    other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "elsewhere"))
    theirs = build!(c, run(41), application_id: other.application_id)

    assert c |> by_build(theirs.id) |> json_response(404) == %{
             "error" => "build_not_found",
             "message" =>
               "EHOS refused the deployment: the application has no such build, or it was removed."
           }

    assert c |> by_build(Ecto.UUID.generate()) |> json_response(404) == %{
             "error" => "build_not_found",
             "message" =>
               "EHOS refused the deployment: the application has no such build, or it was removed."
           }

    assert [%Event{reason: "build_not_found"}, %Event{reason: "build_not_found"}] = refusals()
  end

  test "resolves a commit and latest to the highest run, then attempt, of GitHub's token", c do
    _older = build!(c, run(40, 3))
    newest = build!(c, run(41, 2))
    _first_attempt = build!(c, run(41, 1))

    assert %{"build" => id} = c |> by_build(@commit) |> json_response(201)
    assert id == newest.id

    assert %{"build" => ^id} =
             c |> by_build("latest", %{ref: "refs/heads/main"}) |> json_response(201)
  end

  test "never resolves a commit or latest to a build a person stated, though its ref matches",
       c do
    stated = %{"commit" => @commit, "ref" => "refs/heads/main"}
    _theirs = build!(c, %{}, stated: stated)

    assert c |> by_build(@commit) |> json_response(404) == %{
             "error" => "build_not_found",
             "message" =>
               "EHOS refused the deployment: the application has no such build, or it was removed."
           }

    assert c |> by_build("latest", %{ref: "refs/heads/main"}) |> json_response(404) == %{
             "error" => "build_not_found",
             "message" =>
               "EHOS refused the deployment: the application has no such build, or it was removed."
           }
  end

  test "needs the repository when builds of more than one match, and resolves within it", c do
    ours = build!(c, run(41))
    _fork = build!(c, run(90, 1, %{repository_id: 8, repository: "acme/ledger"}))

    assert c |> by_build(@commit) |> json_response(422) == %{
             "error" => "repository_required",
             "message" =>
               "EHOS refused the deployment: builds of more than one repository match, so the request must name the repository."
           }

    assert %{"build" => id} =
             c |> by_build(@commit, %{repository: "empoweredhouse/LEDGER"}) |> json_response(201)

    assert id == ours.id

    assert c |> by_build(@commit, %{repository: "acme/other"}) |> json_response(404) == %{
             "error" => "build_not_found",
             "message" =>
               "EHOS refused the deployment: the application has no such build, or it was removed."
           }
  end

  test "takes the repository that last registered under the name it is named by", c do
    _deleted = build!(c, run(41))
    recreated = build!(c, run(50, 1, %{repository_id: 9}))
    named = %{repository: "EmpoweredHouse/ledger"}

    assert %{"build" => id} =
             c
             |> by_build("latest", Map.put(named, :ref, "refs/heads/main"))
             |> json_response(201)

    assert id == recreated.id

    # The new repository built no tag: the deleted one's tag is not taken for it.
    _deleted_tag =
      build!(c, run(42, 1, %{ref: "refs/tags/v1", commit: String.duplicate("e", 40)}))

    _newer = build!(c, run(51, 1, %{repository_id: 9, ref: "refs/pull/3/merge"}))

    assert c |> by_build("latest", Map.put(named, :ref, "refs/tags/v1")) |> json_response(404) ==
             %{
               "error" => "build_not_found",
               "message" =>
                 "EHOS refused the deployment: the application has no such build, or it was removed."
             }
  end

  test "makes a deployment that keeps a build from that build's files alone", c do
    build =
      Repo.one!(
        from b in Build,
          where: b.id == ^build!(c, run(41)).id,
          select_merge: %{manifest: b.manifest}
      )

    assert_raise ArgumentError, ~r/its own image and manifest/, fn ->
      Ehos.Deployments.deploy(Scope.for_person(c.administrator), c.target, @image, build.manifest,
        build: build
      )
    end

    other_manifest = String.replace(build.manifest, "\"ledger\"", "\"ledger\" ", global: false)

    assert_raise ArgumentError, ~r/its own image and manifest/, fn ->
      Ehos.Deployments.deploy(Scope.for_person(c.administrator), c.target, @built, other_manifest,
        build: build
      )
    end
  end

  test "is 403 for someone who may not deploy the application there, before a build is sought",
       c do
    other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "elsewhere"))
    elsewhere = person_fixture()
    bind_role(elsewhere, "ehos.application_administrator", {:application, other.application_id})
    build = build!(c, run(41))

    assert %{"error" => "forbidden"} =
             elsewhere
             |> deploy(%{environment: c.target.name, application: "ledger", build: build.id})
             |> json_response(403)

    assert [%Event{reason: "forbidden"}] = refusals()
  end

  test "takes no body, image, stated commit or stray ref beside a build, and decides nothing",
       c do
    build = build!(c, run(41))
    query = %{environment: c.target.name, application: "ledger", build: build.id}

    assert c.administrator |> deploy(query, File.read!(@v2)) |> json_response(422) == %{
             "error" => "invalid",
             "message" =>
               "A deployment of a build has no body: the build holds its manifest and graph documents."
           }

    for extra <- [
          %{image: @image},
          %{commit: @commit},
          %{ref: "refs/heads/main"},
          %{repository: "EmpoweredHouse/ledger"}
        ] do
      assert %{"error" => "invalid"} =
               c.administrator |> deploy(Map.merge(query, extra)) |> json_response(422)
    end

    for bad <- [
          %{build: "latest"},
          %{build: "latest", ref: "refs/heads/../main"},
          %{build: "latest", ref: "main"},
          %{build: "v1.2"},
          %{build: @commit, repository: "not a repository"},
          %{application: nil}
        ] do
      query = query |> Map.merge(bad) |> Map.reject(fn {_key, value} -> is_nil(value) end)
      assert %{"error" => "invalid"} = c.administrator |> deploy(query) |> json_response(422)
    end

    refute Repo.exists?(Deployment)
  end

  test "refuses a multipart body beside a build before reading a part of it", c do
    build = build!(c, run(41))

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{credential(c.administrator)}")
      |> put_req_header("content-type", "multipart/form-data; boundary=b")
      |> post(
        "/api/v1/deployments?" <>
          URI.encode_query(%{environment: c.target.name, application: "ledger", build: build.id}),
        "--b\r\ncontent-disposition: form-data; name=\"manifest\"\r\n\r\n{}\r\n--b--\r\n"
      )

    assert json_response(conn, 422) == %{
             "error" => "invalid",
             "message" =>
               "A deployment of a build has no body: the build holds its manifest and graph documents."
           }

    refute Repo.exists?(Deployment)
  end

  test "gives a deployment's build in the application's history", c do
    build = build!(c, run(41))
    c |> by_build(build.id) |> json_response(201)

    assert %{"in_force" => %{"build" => id}} =
             c.administrator
             |> then(fn person ->
               build_conn()
               |> put_req_header("authorization", "Bearer #{credential(person)}")
               |> get("/api/v1/applications/ledger/environments/#{c.target.name}/deployments")
             end)
             |> json_response(200)

    assert id == build.id
  end

  defp mock_deploy do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _deployment -> :ok end)
  end
end
