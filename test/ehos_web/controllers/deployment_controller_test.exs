defmodule EhosWeb.DeploymentControllerTest do
  # D-52, D-53: POST /api/v1/deployments deploys an image by digest with its manifest, as the console
  # does, for a caller with an ehos credential, and answers each refusal with its own status.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ehos.OpenBao
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Repo

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    %{administrator: administrator, target: target}
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp deploy(conn, person, query, document \\ File.read!(@v2)) do
    conn
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("content-type", "application/json")
    # D-250: a body past 64 KiB says its length, as a client's does.
    |> put_req_header("content-length", Integer.to_string(byte_size(document)))
    |> post("/api/v1/deployments?" <> URI.encode_query(query), document)
  end

  defp refusals do
    Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)
  end

  test "deploys the image, and answers with the deployment and its digests", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    conn = deploy(c.conn, c.administrator, %{environment: c.target.name, image: @image})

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

  # D-129: a person states where it came from, in a form the server checks; it is kept as theirs.
  @tag evidence: "D-129"
  test "keeps a commit and ref a person states, and none when they state neither", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    commit = String.duplicate("3f9c2a1b", 5)

    conn =
      deploy(c.conn, c.administrator, %{
        environment: c.target.name,
        image: @image,
        commit: commit,
        ref: "refs/heads/main"
      })

    assert %{
             "source" => %{
               "kind" => "stated",
               "commit" => ^commit,
               "ref" => "refs/heads/main",
               "stated_by" => stated_by
             }
           } = json_response(conn, 201)

    assert stated_by == c.administrator.email

    conn = deploy(build_conn(), c.administrator, %{environment: c.target.name, image: @image})
    assert %{"source" => nil} = json_response(conn, 201)
  end

  @tag evidence: "D-129"
  test "is 422 for a stated commit or ref outside its form, and decides nothing", c do
    for {key, value} <- [
          commit: "3f9c2a1",
          commit: String.upcase(String.duplicate("a", 40)),
          ref: "refs/heads/ma in",
          # A no-break space, which would read as a space beside GitHub's own label.
          ref: "pull request\u00a0#42",
          # A right-to-left override.
          ref: "refs/heads/\u202emain",
          ref: "refs/heads/../main",
          ref: "refs/heads/main.lock",
          ref: "refs/heads/main.lock/x",
          ref: String.duplicate("a", 256)
        ] do
      conn =
        deploy(build_conn(), c.administrator, %{
          :environment => c.target.name,
          :image => @image,
          key => value
        })

      assert %{"error" => "invalid", "message" => message} = json_response(conn, 422)
      assert message =~ "The #{key} given is refused"
    end

    assert Repo.aggregate(Ehos.Deployments.Deployment, :count) == 0
  end

  @tag evidence: "D-105"
  test "is 409 promotion_required for a production environment, and records it", c do
    production = environment_fixture(%{type: "production"})
    conn = deploy(c.conn, c.administrator, %{environment: production.name, image: @image})

    assert %{"error" => "promotion_required", "message" => message} = json_response(conn, 409)
    assert message =~ "promoting a candidate"
    assert [%Event{reason: "promotion_required"}] = refusals()
  end

  test "is 403 for a caller who may not deploy there, and records it", c do
    conn = deploy(c.conn, person_fixture(), %{environment: c.target.name, image: @image})

    assert json_response(conn, 403) == %{
             "error" => "forbidden",
             "message" => EhosWeb.DeployLive.refusal(:forbidden, c.target.name)
           }

    assert [_] = refusals()
  end

  test "is 404 for an environment of no name EHOS has, and 422 without the parameters", c do
    conn = deploy(c.conn, c.administrator, %{environment: "nowhere", image: @image})

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" => "EHOS has no environment named nowhere. Check the name."
           }

    conn = deploy(build_conn(), c.administrator, %{image: @image})

    assert %{"error" => "invalid", "message" => "A deployment needs the parameters" <> _} =
             json_response(conn, 422)
  end

  @tag evidence: "D-237"
  test "is 422 for an image the installation does not run, naming the prefixes", c do
    Hammox.stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
      ["quay.io/acme/"]
    end)

    conn = deploy(c.conn, c.administrator, %{environment: c.target.name, image: @image})

    assert json_response(conn, 422) == %{
             "error" => "image_not_allowed",
             "message" =>
               "This installation runs only images under quay.io/acme/. Push the image under " <>
                 "one of them, or ask an operator to add its prefix with " <>
                 "`ehosctl upgrade --allowed-image-prefix <prefix>`."
           }
  end

  # D-237, outcome 3: a person's deployment carries nothing GitHub signed, so it is bounded by the
  # installation's prefixes alone, never narrowed to a repository.
  @tag evidence: "D-237"
  test "deploys a person's image of any repository under the installation's prefixes", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    image = "ghcr.io/empoweredhouse/other@sha256:" <> String.duplicate("a", 64)

    conn = deploy(c.conn, c.administrator, %{environment: c.target.name, image: image})

    assert %{"image" => ^image, "state" => "activating"} = json_response(conn, 201)
  end

  test "is 422 for an image by tag, or a manifest refused, with its reasons", c do
    by_tag = deploy(c.conn, c.administrator, %{environment: c.target.name, image: "x:1"})

    assert %{"error" => "invalid_image", "message" => "The image has no valid digest. " <> _} =
             json_response(by_tag, 422)

    refused =
      deploy(build_conn(), c.administrator, %{environment: c.target.name, image: @image}, "{")

    assert %{
             "error" => "invalid",
             "message" => "EHOS refused the deployment: the manifest is refused.",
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
               "EHOS refused the deployment: the environment cannot bind what the manifest needs; " <>
                 "its preview says why."
           }

    assert [%Event{reason: "unbound"}] = refusals()
  end

  # D-99, #503: ledger as an ehos.manifest/v4 that declares a secret.
  defp declaring_a_secret do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v4", "ehos_yaml" => "ehos.yaml/v4"})
    |> put_in(["needs", "secrets"], [%{"name" => "smtp_password"}])
    |> Jason.encode!()
  end

  @tag evidence: "D-99"
  test "is 409 secret_unresolved while a secret the manifest declares has no value there", c do
    stub_openbao()

    query = %{environment: c.target.name, image: @image}
    conn = deploy(c.conn, c.administrator, query, declaring_a_secret())

    assert %{
             "error" => "secret_unresolved",
             "message" => "EHOS refused the deployment: a secret" <> _
           } =
             json_response(conn, 409)

    assert [%Event{reason: "secret_unresolved"}] = refusals()
  end

  @tag evidence: "FM-29"
  test "is 503 secrets_unavailable while OpenBao does not answer and the manifest declares a secret",
       c do
    stub_openbao_unavailable()

    query = %{environment: c.target.name, image: @image}
    conn = deploy(c.conn, c.administrator, query, declaring_a_secret())

    assert json_response(conn, 503) == %{
             "error" => "secrets_unavailable",
             "message" =>
               "EHOS refused the deployment: the secret store did not answer, and the manifest declares secrets."
           }
  end

  test "is 413 too_large for a body larger than a manifest may be", c do
    too_large = String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)

    conn =
      deploy(c.conn, c.administrator, %{environment: c.target.name, image: @image}, too_large)

    assert %{"error" => "too_large", "message" => "The document is larger than " <> _} =
             json_response(conn, 413)

    assert refusals() == []
  end

  test "is 502 when the cluster does not take the objects", c do
    mock_apply_application({:error, :timeout})

    conn = deploy(c.conn, c.administrator, %{environment: c.target.name, image: @image})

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

    # D-105: the preview says what the deployment would, which a production environment refuses.
    @tag evidence: "D-105"
    test "is 409 promotion_required for a production environment, as the deployment is", c do
      production = environment_fixture(%{type: "production"})
      conn = preview(c.conn, c.administrator, %{environment: production.name})

      assert json_response(conn, 409) == %{
               "error" => "promotion_required",
               "message" =>
                 "EHOS refused the deployment: production is reached only by promoting a candidate tried in an ephemeral environment."
             }

      assert [%Event{reason: "promotion_required"}] =
               Repo.all(from e in Event, where: e.action == "deployment.preview")
    end

    defp preview_refusals do
      Repo.all(from e in Event, where: e.action == "deployment.preview" and e.outcome == :refused)
    end

    test "answers what deploying the manifest would do, as the deploy page shows it, and writes nothing",
         c do
      conn = preview(c.conn, c.administrator, %{environment: c.target.name})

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

      assert environment == c.target.name
      assert Enum.all?(needs, &match?(%{"need" => _, "engine" => _, "bound" => _}, &1))
      assert Repo.aggregate(Ehos.Deployments.Deployment, :count) == 0
      assert Ehos.Applications.get_application_by_name(application) == nil
    end

    @tag evidence: "D-140"
    test "says the mail the manifest asks to send, null for none", c do
      assert %{"mail" => nil} =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name})
               |> json_response(200)

      mailing =
        File.read!(@v2)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
        |> put_in(["needs", "mail"], %{
          "level" => "internal",
          "reply_domains" => ~w(b.example.org a.example.org)
        })
        |> Jason.encode!()

      # Sorted, as the manifest digest sorts them, so one version reads one way.
      assert %{
               "mail" => %{
                 "level" => "internal",
                 "reply_domains" => ~w(a.example.org b.example.org)
               }
             } =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name}, mailing)
               |> json_response(200)
    end

    @tag evidence: "D-143"
    test "says the CPU and memory the manifest asks for, null for none", c do
      assert %{"compute" => nil} =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name})
               |> json_response(200)

      computing =
        File.read!(@v2)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
        |> put_in(["needs", "compute"], %{"memory" => "1Gi"})
        |> Jason.encode!()

      assert %{
               "compute" => %{"cpu" => nil, "memory" => "1Gi"},
               "room" => %{"fits" => false, "whose" => "the quota of " <> _}
             } =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name}, computing)
               |> json_response(200)
    end

    @tag evidence: "D-135"
    test "lists the hosts outside the installation the manifest names, empty for none", c do
      assert %{"egress" => []} =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name})
               |> json_response(200)

      reaching =
        File.read!(@v2)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [%{"host" => "registry.example.org", "port" => 8443}])
        |> Jason.encode!()

      assert %{
               "egress" => [
                 %{"host" => "registry.example.org", "port" => 8443, "mail_relay" => false}
               ],
               "diff" => %{"egress_added" => ["registry.example.org:8443"]}
             } =
               c.conn
               |> preview(c.administrator, %{environment: c.target.name}, reaching)
               |> json_response(200)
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

      assert Ehos.Deployments.preview(Scope.for_person(stranger), c.target, document) ==
               {:error, :forbidden}

      [console] = preview_refusals() -- before

      conn = preview(build_conn(), stranger, %{environment: c.target.name}, document)

      assert json_response(conn, 403) == %{
               "error" => "forbidden",
               "message" => EhosWeb.DeployLive.refusal(:forbidden, c.target.name)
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

      assert json_response(conn, 404) == %{
               "error" => "not_found",
               "message" => "EHOS has no environment named nowhere. Check the name."
             }

      conn = preview(build_conn(), c.administrator, %{})

      assert %{"error" => "invalid", "message" => "A deployment's preview needs" <> _} =
               json_response(conn, 422)

      conn = preview(build_conn(), c.administrator, %{environment: c.target.name}, "{")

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

  describe "GET /api/v1/applications/:name/environments/:environment/deployments (#413)" do
    @other_image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

    defp history(conn, person, name, environment, query \\ %{}) do
      conn
      |> put_req_header("authorization", "Bearer #{credential(person)}")
      |> get(~p"/api/v1/applications/#{name}/environments/#{environment}/deployments?#{query}")
    end

    defp read_refusals do
      Repo.all(
        from e in Event,
          where: e.action == "deployment.read" and e.outcome == :refused,
          order_by: e.occurred_at
      )
    end

    # One in force, one the cluster did not take, and one refused before it was decided.
    defp deployed(c) do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      scope = Scope.for_person(c.administrator)
      document = File.read!(@v2)
      {:ok, first} = Ehos.Deployments.deploy(scope, c.target, @image, document)

      mock_apply_deployment({:error, {:invalid, "spec.image: no"}})

      {:error, {:cluster_refused, failed}} =
        Ehos.Deployments.deploy(scope, c.target, @other_image, document)

      # A manifest that needs no database, where ledger used one, is refused (D-54).
      without_needs = document |> Jason.decode!() |> Map.delete("needs") |> Jason.encode!()

      {:error, :database_kept} =
        Ehos.Deployments.deploy(scope, c.target, @image, without_needs)

      {first, failed}
    end

    test "answers the deployment in force with its state, and those before it with why", c do
      {first, failed} = deployed(c)
      email = c.administrator.email

      assert %{
               "application" => "ledger",
               "environment" => environment,
               "in_force" => in_force,
               "addresses" => [address],
               "before" => [refused, listed]
             } =
               c.conn
               |> history(c.administrator, "ledger", c.target.name)
               |> json_response(200)

      assert environment == c.target.name
      assert address =~ "https://ledger.#{c.target.name}."

      assert %{
               "kind" => "deployment",
               "id" => id,
               "state" => "activating",
               "image" => @image,
               "manifest_digest" => "sha256:" <> _,
               "failure" => nil,
               "promotion" => nil,
               "next" => nil,
               "by" => ^email,
               "at" => at
             } = in_force

      assert id == first.id
      assert {:ok, _at, 0} = DateTime.from_iso8601(at)

      assert %{"kind" => "deployment", "id" => failed_id, "state" => "failed"} = listed
      assert failed_id == failed.id
      assert listed["failure"] =~ "spec.image"

      assert %{
               "kind" => "refused",
               "id" => _event,
               "image" => @image,
               "digest" => "sha256:" <> _,
               "by" => ^email,
               "why" => why,
               "at" => _
             } = refused

      assert why == "ledger used a database in #{c.target.name}, which stays bound"

      # An allowed read is not recorded.
      assert read_refusals() == []
    end

    @tag evidence: "D-EI"
    test "says what the domain feed made of each deployment activated in production", c do
      feed = Ehos.DomainFeedFixtures.feed(c.administrator)
      graph = [Ehos.DomainFeedFixtures.graph(feed, "Bookkeeping")]
      first = Ehos.DomainFeedFixtures.activated(feed, graph)
      assert Ehos.DomainFeed.render_next() == {:rendered, :item}
      _pending = Ehos.DomainFeedFixtures.activated(feed, graph)

      assert %{"in_force" => in_force, "before" => [before]} =
               c.conn
               |> history(c.administrator, feed.application, feed.environment)
               |> json_response(200)

      assert in_force["domain_feed"] == %{"outcome" => "pending", "item" => nil, "reason" => nil}

      assert before["domain_feed"] == %{
               "outcome" => "item",
               "item" => Ehos.DomainFeedFixtures.item(feed, first),
               "reason" => nil
             }
    end

    # A build's `ei_export` says the same, to whoever may read the application's builds.
    @tag evidence: "D-EI"
    test "says of each deployment whether it exports, and why EHOS refused its export document",
         c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      scope = Scope.for_person(c.administrator)

      for options <- [
            [],
            [ei_export: Ehos.EiExportFixtures.export_bytes()],
            [ei_export: "[]"]
          ],
          do:
            {:ok, _} = Ehos.Deployments.deploy(scope, c.target, @image, File.read!(@v2), options)

      assert %{"in_force" => refused, "before" => [exporting, silent]} =
               c.conn
               |> history(c.administrator, "ledger", c.target.name)
               |> json_response(200)

      assert refused["ei_export"] == %{
               "state" => "paused",
               "reasons" => ["export document: the export document must be a JSON object"]
             }

      assert exporting["ei_export"] == %{"state" => "exported", "reasons" => []}
      assert silent["ei_export"] == %{"state" => "none", "reasons" => []}
    end

    # #802: the deployment decided next, and what it changed.
    test "names for each deployment before the one decided next, and what it changed", c do
      {_first, failed} = deployed(c)
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      scope = Scope.for_person(c.administrator)
      {:ok, last} = Ehos.Deployments.deploy(scope, c.target, @other_image, File.read!(@v2))

      assert %{"in_force" => %{"id" => in_force, "next" => nil}, "before" => before} =
               c.conn
               |> history(c.administrator, "ledger", c.target.name)
               |> json_response(200)

      assert in_force == last.id
      [to_last, to_failed] = for %{"kind" => "deployment", "next" => next} <- before, do: next

      assert to_failed == %{
               "id" => failed.id,
               "state" => "failed",
               "at" => DateTime.to_iso8601(failed.inserted_at),
               "changed" => ["image"],
               "secrets" => []
             }

      # The same image and manifest deployed again after the failed one: nothing changed.
      assert %{"id" => id, "state" => "activating", "changed" => [], "secrets" => []} = to_last
      assert id == last.id
    end

    test "is 403 for a caller who may read neither, and records it as a refused deployment.read",
         c do
      _deployed = deployed(c)
      stranger = person_fixture()

      assert json_response(history(c.conn, stranger, "ledger", c.target.name), 403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot read the deployments of ledger in #{c.target.name}. Ask a person " <>
                   "who manages role bindings for a role that grants ehos.application.deploy or " <>
                   "ehos.application.register there."
             }

      application = Ehos.Applications.get_application_by_name("ledger")

      assert [
               %Event{
                 reason: "missing_capability",
                 capability: "ehos.application.deploy",
                 via: :api
               } = row
             ] = read_refusals()

      assert row.actor_id == stranger.id
      assert row.application_id == application.id
      assert row.environment_id == c.target.id
    end

    test "is 404 for an unknown name only to someone who could read every application's", c do
      _deployed = deployed(c)

      for {name, environment} <- [{"nothing-here", c.target.name}, {"ledger", "nowhere"}] do
        assert %{"error" => "not_found"} =
                 build_conn()
                 |> history(c.administrator, name, environment)
                 |> json_response(404)
      end

      assert read_refusals() == []

      # Anyone else is refused as for names that exist, and the record keeps what they gave.
      stranger = person_fixture()

      assert %{"error" => "forbidden"} =
               c.conn
               |> history(stranger, "nothing-here", c.target.name)
               |> json_response(403)

      assert [row] = read_refusals()
      assert row.application_id == nil

      assert row.details == %{
               "application" => "nothing-here",
               "environment" => c.target.name
             }
    end

    test "is answered to someone who may deploy there without registering", c do
      _deployed = deployed(c)
      ledger = Ehos.Applications.get_application_by_name("ledger")
      deployer = person_fixture()
      bind_role(deployer, "ehos.platform_operator", {:application, ledger.id, c.target.id})

      assert %{"in_force" => %{"state" => "activating"}} =
               c.conn
               |> history(deployer, "ledger", c.target.name)
               |> json_response(200)

      assert read_refusals() == []
    end

    test "tells an unknown environment to someone who may read the application in any", c do
      _deployed = deployed(c)
      ledger = Ehos.Applications.get_application_by_name("ledger")
      everywhere = person_fixture()
      bind_role(everywhere, "ehos.application_administrator", {:application, ledger.id})

      assert c.conn
             |> history(everywhere, "ledger", "nowhere")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" =>
                 "EHOS has no application ledger, or no environment nowhere. Check the names."
             }

      assert read_refusals() == []

      # Someone who may read it in one environment only cannot tell, and is refused for ledger.
      here = person_fixture()

      bind_role(
        here,
        "ehos.application_administrator",
        {:application, ledger.id, c.target.id}
      )

      assert build_conn()
             |> history(here, "ledger", "nowhere")
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot read the deployments of ledger in nowhere. Ask a person who manages role bindings for a role that grants ehos.application.deploy or ehos.application.register there."
             }

      assert [%Event{application_id: application_id, environment_id: nil} = row] =
               read_refusals()

      assert application_id == ledger.id and row.actor_id == here.id
    end

    test "bounds each list by limit, from 1 to 50, and refuses any other", c do
      _deployed = deployed(c)
      scope = Scope.for_person(c.administrator)
      without_needs = File.read!(@v2) |> Jason.decode!() |> Map.delete("needs") |> Jason.encode!()

      {:error, :database_kept} =
        Ehos.Deployments.deploy(scope, c.target, @image, without_needs)

      assert %{"before" => [_, _, _]} =
               c.conn
               |> history(c.administrator, "ledger", c.target.name)
               |> json_response(200)

      assert %{"before" => before, "in_force" => %{}} =
               build_conn()
               |> history(c.administrator, "ledger", c.target.name, %{limit: 1})
               |> json_response(200)

      assert before |> Enum.map(& &1["kind"]) |> Enum.sort() == ["deployment", "refused"]

      for limit <- ["0", "51", "1.5", "x", ""] do
        assert build_conn()
               |> history(c.administrator, "ledger", c.target.name, %{limit: limit})
               |> json_response(422) == %{
                 "error" => "invalid",
                 "message" => "limit is a whole number from 1 to 50."
               }
      end

      assert read_refusals() == []
    end
  end

  defp mock_apply_application(result),
    do: stub(ClusterMock, :apply_application, fn _name -> result end)

  defp mock_apply_deployment(result),
    do: stub(ClusterMock, :apply_deployment, fn _deployment -> result end)
end
