defmodule EhosWeb.BuildControllerTest do
  # D-146 (#1032): a pipeline registers each build it publishes, with the bundle one command wrote
  # and the commit GitHub's token names; a person may register one too, stated by them. One build
  # is kept per run attempt, and registrations of an application are bounded a minute.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubAccountsFixtures
  import Ehos.GitHubTokenFixtures
  import Ehos.GraphDocumentFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Builds.Build
  alias Ehos.DeploymentIdentities
  alias Ehos.Landscape.GraphDocument
  alias Ehos.Repo
  alias Ehos.SignIn

  @moduletag evidence: "D-146"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @other "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @boundary "ehos-build-boundary"
  @main %{"ref" => "refs/heads/main", "event_name" => "push"}

  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    repository_id = System.unique_integer([:positive])
    actor_id = System.unique_integer([:positive])

    {:ok, _trust} =
      DeploymentIdentities.trust(admin, application.name, %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => repository_id,
        "refs" => ["refs/pull/*/merge", "refs/heads/main"]
      })

    grace = person_fixture()
    bind_role(grace, "ehos.application_administrator", {:application, application.id})
    now = DateTime.utc_now(:second)

    github_account_fixture(grace,
      github_id: actor_id,
      login: "grace",
      linked_at: now,
      proof: :run_claim
    )

    %{
      application: application,
      administrator: administrator,
      grace: grace,
      repository_id: repository_id,
      actor_id: actor_id
    }
  end

  # A pipeline's credential, exchanged for GitHub's token of a run with `changes`.
  defp credential(c, changes \\ @main) do
    claims =
      claims(
        Map.merge(
          %{
            "repository_id" => to_string(c.repository_id),
            "actor_id" => to_string(c.actor_id),
            "sha" => String.duplicate("c", 40),
            "run_id" => "51001"
          },
          changes
        )
      )

    {:ok, %{"access_token" => credential}} =
      SignIn.token(%{
        "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id" => "github-actions",
        "subject_token" => token(claims),
        "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
        "audience" => "ehos"
      })

    credential
  end

  defp person_credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp file(path, bytes),
    do: %{"path" => path, "bytes" => byte_size(bytes), "sha256" => sha256(bytes)}

  # The parts of a registration: the build's own, the bundle's index, the manifest, each document.
  defp parts(opts \\ []) do
    manifest = Keyword.get(opts, :manifest, File.read!(@v2))
    graph = Keyword.get(opts, :graph, [ledger_graph()])

    index =
      Keyword.get_lazy(opts, :index, fn ->
        Jason.encode!(%{
          "schema" => "ehos.bundle/v1",
          "manifest" => file("ehos.manifest.json", manifest),
          "graph" =>
            graph
            |> Enum.with_index()
            |> Enum.map(fn {bytes, n} -> file("graph/d#{n}.json", bytes) end)
        })
      end)

    build =
      Jason.encode!(%{
        "image" => Keyword.get(opts, :image, @image),
        "stated" => Keyword.get(opts, :stated, %{"title" => "Lend a book for longer"})
      })

    [{"build", build}, {"bundle", index}, {"manifest", manifest}] ++
      Enum.map(graph, &{"graph", &1})
  end

  defp multipart(parts) do
    Enum.map_join(parts, fn {name, bytes} ->
      "--#{@boundary}\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n\r\n#{bytes}\r\n"
    end) <> "--#{@boundary}--\r\n"
  end

  defp fill(bucket, most \\ 60),
    do:
      for(_n <- 1..most, do: Ehos.RateLimitImpl.hit("build.register:#{bucket}", 60_000, most, 1))

  defp register(credential, parts, name \\ "ledger") do
    build_conn()
    |> put_req_header("authorization", "Bearer #{credential}")
    |> put_req_header("content-type", "multipart/form-data; boundary=#{@boundary}")
    |> post("/api/v1/applications/#{name}/builds", multipart(parts))
  end

  defp events(outcome),
    do: Repo.all(from e in Event, where: e.action == "build.register" and e.outcome == ^outcome)

  describe "a pipeline" do
    test "registers a build named by its exchange's run, never by what it sends", c do
      conn = register(credential(c), parts())

      assert %{"build" => build} = json_response(conn, 201)

      assert build["source"] == %{
               "kind" => "github_run",
               "repository_id" => c.repository_id,
               "repository" => "EmpoweredHouse/ledger",
               "ref" => "refs/heads/main",
               "commit" => String.duplicate("c", 40),
               "event" => "push",
               "workflow" =>
                 "EmpoweredHouse/ledger/.github/workflows/preview.yml@refs/pull/7/merge",
               "run_id" => 51_001,
               "run_attempt" => 1
             }

      assert build["stated"] == %{"title" => "Lend a book for longer"}
      assert build["image_digest"] == "sha256:" <> String.duplicate("a", 64)
      assert build["bundle_digest"] =~ ~r/\A[0-9a-f]{64}\z/

      kept = Repo.get!(Build, build["id"])

      # Kept as sent, and read only by what deploys it.
      assert Repo.one!(from b in Build, where: b.id == ^kept.id, select: b.manifest) ==
               File.read!(@v2)

      assert kept.registered_by_id == c.grace.id

      assert [%GraphDocument{domain: "ledger"}] =
               Repo.all(
                 from g in GraphDocument,
                   join: l in "build_graph_documents",
                   on: l.graph_document_id == g.id,
                   where: l.build_id == type(^kept.id, :binary_id)
               )

      assert [%Event{details: %{"build_id" => id, "run_id" => 51_001}}] = events(:allowed)
      assert id == kept.id
    end

    test "states no commit or ref of its own: GitHub's token names them", c do
      conn = register(credential(c), parts(stated: %{"commit" => String.duplicate("d", 40)}))

      assert %{"error" => "invalid", "reasons" => [reason]} = json_response(conn, 422)
      assert reason =~ "stated.commit: is GitHub's token's for a pipeline"
      assert [_refused] = events(:refused)
      refute Repo.exists?(Build)
    end

    test "registering the same run attempt again gets the build kept, and another bundle is refused",
         c do
      credential = credential(c)
      %{"build" => %{"id" => id}} = credential |> register(parts()) |> json_response(201)

      assert %{"build" => %{"id" => ^id}} = credential |> register(parts()) |> json_response(200)

      assert credential |> register(parts(image: @other)) |> json_response(409) == %{
               "error" => "already_registered",
               "message" => "This run attempt registered a build with another image or bundle."
             }

      assert Repo.aggregate(Build, :count) == 1
    end

    # Each with a credential of its own: one credential reads one registration at a time (#1033).
    test "two registrations of one run attempt at once keep one build", c do
      statuses =
        [credential(c), credential(c)]
        |> Enum.map(fn credential ->
          Task.async(fn -> register(credential, parts()).status end)
        end)
        |> Enum.map(&Task.await(&1, 10_000))

      assert Enum.sort(statuses) == [200, 201]
      assert Repo.aggregate(Build, :count) == 1
    end

    test "one bundle from two runs is two builds", c do
      assert c |> credential() |> register(parts()) |> json_response(201)

      assert c
             |> credential(Map.put(@main, "run_id", "51002"))
             |> register(parts())
             |> json_response(201)

      assert Repo.aggregate(Build, :count) == 2
    end

    test "of a pull request registers a build of its merge commit", c do
      pull_request = %{"ref" => "refs/pull/7/merge", "event_name" => "pull_request"}

      assert %{"build" => %{"ref" => "refs/pull/7/merge"}} =
               c |> credential(pull_request) |> register(parts()) |> json_response(201)
    end

    test "may not read builds, which only people do", c do
      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer #{credential(c)}")
        |> get("/api/v1/applications/ledger/builds")

      # The credential is refused on every route D-110 and D-146 do not list.
      assert conn.status == 403
    end
  end

  describe "a registration" do
    test "is refused when a file is not the one bundle.json names", c do
      graph = [ledger_graph()]
      index = parts(graph: graph) |> List.keyfind("bundle", 0) |> elem(1)
      changed = String.replace(File.read!(@v2), "ledger", "ledger", global: false) <> " "

      conn = register(credential(c), parts(manifest: changed, index: index))

      assert %{"reasons" => ["manifest: is not the one bundle.json names" <> _]} =
               json_response(conn, 422)
    end

    # D-175: a registered workload never changes its kind.
    @tag evidence: "D-175"
    test "is refused for a utility service's manifest under an application's name", c do
      service =
        Jason.encode!(%{
          "schema" => "ehos.manifest/v9",
          "ehos_yaml" => "ehos.yaml/v8",
          "kind" => "service",
          "application" => "ledger",
          "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
        })

      conn = register(credential(c), parts(manifest: service, graph: []))

      assert json_response(conn, 422)["reasons"] == [
               "manifest: kind: ledger is registered as an application, and the manifest is " <>
                 "a utility service's. A registered name never changes its kind"
             ]

      assert Repo.all(Build) == []
    end

    test "is refused for another application's manifest", c do
      office = File.read!("test/support/fixtures/manifests/office.json")
      conn = register(credential(c), parts(manifest: office, graph: []))
      assert %{"error" => "invalid", "reasons" => [reason | _]} = json_response(conn, 422)
      assert reason =~ "manifest:"
    end

    test "is refused, and keeps nothing, for a graph document that is not JSON", c do
      conn = register(credential(c), parts(graph: [ledger_graph(), "not json"]))

      assert json_response(conn, 422) == %{
               "error" => "invalid",
               "message" => "The build is refused.",
               "reasons" => [
                 "graph document 2: the graph document is not JSON: " <>
                   ~s(unexpected byte at position 0: 0x6E \("n"\))
               ]
             }

      assert Repo.all(Build) == []
      assert Repo.all(GraphDocument) == []
    end

    test "is refused for an image not pinned by digest", c do
      conn = register(credential(c), parts(image: "ghcr.io/empoweredhouse/ledger:latest"))
      assert %{"error" => "invalid_image"} = json_response(conn, 422)
    end

    @tag evidence: "D-237"
    test "is refused, and recorded, for an image the installation does not run, naming why", c do
      Hammox.stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["ghcr.io/empoweredhouse/"]
      end)

      image = "ghcr.io/client-org/demo@sha256:" <> String.duplicate("a", 64)
      conn = register(credential(c), parts(image: image))

      assert json_response(conn, 422) == %{
               "error" => "image_not_allowed",
               "message" =>
                 "This installation runs only images under ghcr.io/empoweredhouse/. Push the " <>
                   "image under one of them, or ask an operator to add its prefix with " <>
                   "`ehosctl upgrade --allowed-image-prefix <prefix>`."
             }

      assert [%{reason: "image_not_allowed", details: details}] = events(:refused)

      # The run's fields, as an allowed build's, so the record names which run sent the image.
      assert Map.delete(details, "on_behalf_of") == %{
               "application" => "ledger",
               "image" => image,
               "allowed_prefixes" => ["ghcr.io/empoweredhouse/"],
               "repository" => "EmpoweredHouse/ledger",
               "ref" => "refs/heads/main",
               "commit" => String.duplicate("c", 40),
               "run_id" => 51_001,
               "run_attempt" => 1
             }

      assert Repo.all(Build) == []
    end

    @tag evidence: "D-237"
    test "a run attempt registered before its prefix was taken away still gets its build", c do
      credential = credential(c)
      %{"build" => %{"id" => id}} = credential |> register(parts()) |> json_response(201)

      Hammox.stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["quay.io/acme/"]
      end)

      assert %{"build" => %{"id" => ^id}} = credential |> register(parts()) |> json_response(200)
      assert Repo.aggregate(Build, :count) == 1
    end

    test "is refused for a bundle.json outside its schema", c do
      conn = register(credential(c), parts(index: ~s({"schema": "ehos.bundle/v1"})))
      assert %{"reasons" => reasons} = json_response(conn, 422)
      assert Enum.any?(reasons, &String.starts_with?(&1, "bundle.json"))
    end

    test "is refused, and recorded, to someone who may not deploy the application", _c do
      stranger = person_fixture()
      conn = register(person_credential(stranger), parts())

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" =>
                 "Registering a build takes ehos.application.deploy on the application; reading them, a right to deploy, register or approve anywhere in it."
             }

      assert [_refused] = events(:refused)
    end

    test "by one application's pipeline is refused for another application", c do
      other = "other#{System.unique_integer([:positive])}"
      submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), other))

      conn = register(credential(c), parts(), other)

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" =>
                 "Registering a build takes ehos.application.deploy on the application; reading them, a right to deploy, register or approve anywhere in it."
             }

      assert [%Event{outcome: :refused}] = events(:refused)
    end

    test "refused for who calls is recorded at most 60 times a minute of one principal", _c do
      stranger = person_fixture()

      for _n <- 1..60,
          do:
            Ehos.RateLimitImpl.hit(
              "build.register_refused:principal:#{stranger.id}",
              60_000,
              60,
              1
            )

      conn = register(person_credential(stranger), parts())

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" =>
                 "Registering a build takes ehos.application.deploy on the application; reading them, a right to deploy, register or approve anywhere in it."
             }

      assert events(:refused) == []
    end

    test "says at most 50 reasons, and refuses a stated mapping past its fields at once", c do
      wrong = for _n <- 1..60, do: %{"commit" => "x", "title" => "y"}
      conn = register(credential(c), parts(stated: %{"commits" => wrong}))
      assert %{"reasons" => reasons} = json_response(conn, 422)
      assert length(reasons) == 51
      assert List.last(reasons) == "and 10 more reasons, not listed"

      many = Map.new(1..1_000, &{"k#{&1}", &1})
      conn = register(credential(c, Map.put(@main, "run_id", "51009")), parts(stated: many))
      assert %{"reasons" => ["stated: must hold only " <> _]} = json_response(conn, 422)
    end

    test "of an application that does not exist is not found", c do
      assert c |> credential() |> register(parts(), "none") |> json_response(404) == %{
               "error" => "not_found",
               "message" => "No such application."
             }
    end

    test "past 60 a minute of the application and ref is refused, counted and not recorded", c do
      fill("#{c.application.id}:ref:refs/heads/main")

      conn = register(credential(c), parts())
      assert %{"error" => "too_many_calls"} = json_response(conn, 429)
      assert [seconds] = get_resp_header(conn, "retry-after")
      assert String.to_integer(seconds) in 1..60
      assert events(:refused) == []
      refute Repo.exists?(Build)
    end

    # #1033: a pull request's workflow spends its own ref's registrations, never main's.
    test "past 60 a minute of a pull request's ref leaves main's to register", c do
      pull_request = %{"ref" => "refs/pull/7/merge", "event_name" => "pull_request"}
      fill("#{c.application.id}:ref:refs/pull/7/merge")

      assert c |> credential(pull_request) |> register(parts()) |> json_response(429)
      assert c |> credential() |> register(parts()) |> json_response(201)
    end

    test "past 240 a minute of the application, on any ref, is refused", c do
      fill("#{c.application.id}", 240)

      assert c |> credential() |> register(parts()) |> json_response(429)
    end

    test "of a person are counted as theirs, apart from any pipeline's", c do
      fill("#{c.application.id}:principal:#{c.grace.id}")

      assert c.grace |> person_credential() |> register(parts()) |> json_response(429)
      assert c |> credential() |> register(parts()) |> json_response(201)
    end
  end

  # D-237, outcome 3: a pipeline of EmpoweredHouse/ledger registers only the images of its own
  # repository on ghcr.io, by the repository GitHub's token named, lowercased.
  describe "a pipeline's image" do
    @digest "@sha256:" <> String.duplicate("a", 64)

    # Each registration a run of its own, so none is the attempt registered before.
    defp run(c, image),
      do:
        c
        |> credential(Map.put(@main, "run_id", "#{System.unique_integer([:positive])}"))
        |> register(parts(image: image))

    @tag evidence: "D-237"
    test "is registered under the path of its repository, or under that path after a slash", c do
      for image <- ["ghcr.io/empoweredhouse/ledger", "ghcr.io/empoweredhouse/ledger/worker"] do
        assert %{"build" => %{"image" => image_kept}} =
                 json_response(run(c, image <> @digest), 201)

        assert image_kept == image <> @digest
      end
    end

    @tag evidence: "D-237"
    test "is refused, and recorded, outside the path of its repository, naming that path", c do
      for image <- [
            "ghcr.io/empoweredhouse/ledger-x",
            "ghcr.io/empoweredhouse/ledgerx",
            "ghcr.io/empoweredhouse/other"
          ] do
        assert json_response(run(c, image <> @digest), 422) == %{
                 "error" => "image_not_allowed",
                 "message" =>
                   "This pipeline can register or deploy only images under " <>
                     "ghcr.io/empoweredhouse/ledger, the path of the repository it runs in. " <>
                     "Push the image under that path, or ask a person who can deploy the " <>
                     "application to deploy it."
               }
      end

      assert Repo.all(Build) == []

      # Each a run of its own, whose number the record keeps beside the run's other fields.
      refusals =
        for e <- events(:refused),
            do: {e.reason, Map.drop(e.details, ["on_behalf_of", "run_id", "run_attempt"])}

      assert refusals ==
               for(
                 image <- [
                   "ghcr.io/empoweredhouse/ledger-x",
                   "ghcr.io/empoweredhouse/ledgerx",
                   "ghcr.io/empoweredhouse/other"
                 ],
                 do:
                   {"image_not_allowed",
                    %{
                      "application" => "ledger",
                      "image" => image <> @digest,
                      "allowed_repository" => "ghcr.io/empoweredhouse/ledger",
                      "repository" => "EmpoweredHouse/ledger",
                      "ref" => "refs/heads/main",
                      "commit" => String.duplicate("c", 40)
                    }}
               )
    end

    # The installation's prefixes are checked first: an image outside both is refused, and
    # recorded, for them.
    @tag evidence: "D-237"
    test "outside the installation's prefixes too is refused for those prefixes", c do
      Hammox.stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["quay.io/acme/"]
      end)

      conn = run(c, "ghcr.io/empoweredhouse/other" <> @digest)

      assert %{"error" => "image_not_allowed", "message" => "This installation runs only " <> _} =
               json_response(conn, 422)

      assert [%{reason: "image_not_allowed", details: details}] = events(:refused)
      assert details["allowed_prefixes"] == ["quay.io/acme/"]
      refute Map.has_key?(details, "allowed_repository")
    end

    # A run attempt keeps the build it registered, as a retry after a lost answer gets it: here
    # its first registration came while GitHub named the repository otherwise, by the same id.
    @tag evidence: "D-237"
    test "registered before by its run attempt is given again, though outside its path now", c do
      image = "ghcr.io/empoweredhouse/other" <> @digest
      run = Map.put(@main, "run_id", "#{System.unique_integer([:positive])}")

      %{"build" => %{"id" => id}} =
        c
        |> credential(Map.put(run, "repository", "EmpoweredHouse/other"))
        |> register(parts(image: image))
        |> json_response(201)

      assert %{"build" => %{"id" => ^id}} =
               c |> credential(run) |> register(parts(image: image)) |> json_response(200)

      assert Repo.aggregate(Build, :count) == 1
    end

    @tag evidence: "D-237"
    test "on another registry the installation allows is not narrowed", c do
      image = "registry.example.com/team/other" <> @digest
      assert %{"build" => %{"image" => ^image}} = json_response(run(c, image), 201)
    end

    @tag evidence: "D-237"
    test "of a person is not narrowed", c do
      image = "ghcr.io/empoweredhouse/other" <> @digest
      conn = register(person_credential(c.grace), parts(image: image))

      assert %{"build" => %{"image" => ^image}} = json_response(conn, 201)
    end
  end

  describe "a person" do
    test "registers a build with no token's fields, as stated by them", c do
      stated = %{"commit" => String.duplicate("e", 40), "ref" => "refs/heads/main"}
      conn = register(person_credential(c.grace), parts(stated: stated))

      # A ref they state is theirs, never the token's: it stays under `stated`.
      assert %{"build" => %{"source" => nil, "stated" => ^stated, "ref" => nil} = build} =
               json_response(conn, 201)

      assert build["registered_by"] == c.grace.email
      assert %Build{run_id: nil, repository_id: nil} = Repo.get!(Build, build["id"])
    end

    test "reads an application's builds, newest first and by ref", c do
      c |> credential() |> register(parts()) |> json_response(201)

      c
      |> credential(%{
        "ref" => "refs/pull/7/merge",
        "event_name" => "pull_request",
        "run_id" => "51003"
      })
      |> register(parts())
      |> json_response(201)

      read = fn query ->
        build_conn()
        |> put_req_header("authorization", "Bearer #{person_credential(c.grace)}")
        |> get("/api/v1/applications/ledger/builds" <> query)
        |> json_response(200)
      end

      assert %{"builds" => [%{"ref" => "refs/pull/7/merge"}, %{"ref" => "refs/heads/main"}]} =
               read.("")

      assert %{"builds" => [%{"ref" => "refs/heads/main"}]} = read.("?ref=refs/heads/main")
      assert %{"builds" => [_one]} = read.("?limit=1")
    end

    test "never finds a build by a ref they stated, nor loads a manifest to list them", c do
      stated = %{"commit" => String.duplicate("e", 40), "ref" => "refs/heads/main"}
      c.grace |> person_credential() |> register(parts(stated: stated)) |> json_response(201)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer #{person_credential(c.grace)}")
        |> get("/api/v1/applications/ledger/builds?ref=refs/heads/main")

      assert json_response(conn, 200) == %{"builds" => []}

      assert {:ok, [%Build{manifest: nil}]} =
               Ehos.Builds.list(Scope.for_person(c.grace), "ledger")
    end

    test "with nothing in the application reads none, and the refusal is recorded", _c do
      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer #{person_credential(person_fixture())}")
        |> get("/api/v1/applications/ledger/builds")

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" =>
                 "Registering a build takes ehos.application.deploy on the application; reading them, a right to deploy, register or approve anywhere in it."
             }

      assert Repo.exists?(
               from e in Event, where: e.action == "build.read" and e.outcome == :refused
             )
    end
  end

  test "the bundle's schema is served as priv/schemas holds it", _c do
    conn = get(build_conn(), "/schemas/ehos.bundle/v1.json")
    assert conn.resp_body == File.read!("priv/schemas/ehos.bundle/v1.json")
    assert get_resp_header(conn, "content-type") == ["application/schema+json; charset=utf-8"]

    # D-EI: what ehosctl asks for before it sends a bundle's export document.
    assert get(build_conn(), "/schemas/ehos.bundle/v4.json").resp_body ==
             File.read!("priv/schemas/ehos.bundle/v4.json")

    assert get(build_conn(), "/schemas/ehos.bundle/v9.json").status == 404
  end
end
