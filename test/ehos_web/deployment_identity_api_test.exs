defmodule EhosWeb.DeploymentIdentityAPITest do
  # D-110 (#530): what a pipeline's credential may call. It is admitted only on the routes that make,
  # extend, remove and read its application's ephemeral environments and deploy there, kept there by
  # Ehos.Authority, checked on each call, and refused everywhere else with a row; a workload's
  # credential is refused where it is admitted (FM-17). A candidate it deploys is the person's, who
  # may then not approve its promotion.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubAccountsFixtures
  import Ehos.GitHubTokenFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Builds.Build
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.{DeploymentIdentity, GitHubAccount}
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Landscape
  alias Ehos.Promotions
  alias Ehos.Repo
  alias Ehos.SignIn

  @moduletag evidence: "D-110"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()
    mock_delete_environment()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    template = "sandbox-#{System.unique_integer([:positive])}"
    {:ok, created} = Templates.create(admin, %{"name" => template})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, created, resource_fixture(serves: :non_production))

    repository_id = System.unique_integer([:positive])
    actor_id = System.unique_integer([:positive])

    {:ok, trust} =
      DeploymentIdentities.trust(admin, application.name, %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => repository_id,
        "refs" => ["refs/pull/*/merge", "refs/heads/main"]
      })

    grace = person_fixture()
    bind_role(grace, "ehos.application_administrator", {:application, application.id})
    bind_role(grace, "ehos.process_owner", {:application, application.id})
    now = DateTime.utc_now(:second)

    link =
      github_account_fixture(grace,
        github_id: actor_id,
        login: "grace",
        linked_at: now,
        proof: :run_claim
      )

    c = %{
      admin: admin,
      administrator: administrator,
      application: application,
      production: production,
      template: template,
      trust: trust,
      grace: grace,
      link: link,
      repository_id: repository_id,
      actor_id: actor_id
    }

    Map.put(c, :credential, credential(c))
  end

  # A run of the main branch, which reaches every ephemeral environment of its application
  # (D-110); a pull request's run reaches its own alone (D-121).
  defp credential(c, changes \\ %{"ref" => "refs/heads/main", "event_name" => "push"}) do
    claims =
      claims(
        Map.merge(
          %{
            "repository_id" => to_string(c.repository_id),
            "actor_id" => to_string(c.actor_id)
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

  defp as(conn, credential) do
    conn
    |> put_req_header("authorization", "Bearer #{credential}")
    |> put_req_header("content-type", "application/json")
  end

  defp ephemeral(c, name \\ nil) do
    name = name || "#{c.application.name}-pr-#{System.unique_integer([:positive])}"

    conn =
      build_conn()
      |> as(c.credential)
      |> post(~p"/api/v1/environments", %{
        name: name,
        type: "ephemeral",
        application: c.application.name,
        template: c.template
      })

    {conn, name}
  end

  defp deploy(c, environment) do
    build_conn()
    |> as(c.credential)
    |> post(
      "/api/v1/deployments?" <> URI.encode_query(%{environment: environment, image: @image}),
      File.read!(@v2)
    )
  end

  defp api_calls(c),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "api.call" and e.subject_id == ^c.trust.id,
          order_by: e.occurred_at
      )

  describe "on the routes it may call" do
    test "it makes an ephemeral environment, deploys a candidate there and removes it, each the person's",
         c do
      {conn, name} = ephemeral(c)
      assert %{"environment" => %{"name" => ^name}} = json_response(conn, 201)
      environment = Repo.get_by!(Environment, name: name)
      assert environment.created_by_id == c.grace.id

      assert %{"deployment" => id} = json_response(deploy(c, name), 201)
      deployment = Repo.get!(Deployment, id)
      assert deployment.deployed_by_id == c.grace.id
      assert deployment.deployed_through_id == c.trust.id

      read = build_conn() |> as(c.credential) |> get(~p"/api/v1/environments/#{name}")
      assert %{"environment" => %{"name" => ^name}} = json_response(read, 200)

      history =
        build_conn()
        |> as(c.credential)
        |> get(~p"/api/v1/applications/#{c.application.name}/environments/#{name}/deployments")

      assert json_response(history, 200)

      removed =
        build_conn()
        |> as(c.credential)
        |> delete(~p"/api/v1/environments/#{name}?confirm=#{name}")

      assert json_response(removed, 200)

      # Each decision is the identity's, naming the person it acted for.
      assert %Event{actor_id: actor, details: %{"on_behalf_of" => person}} =
               Repo.one!(
                 from e in Event,
                   where: e.action == "environment.create" and e.outcome == :allowed,
                   order_by: [desc: e.occurred_at],
                   limit: 1
               )

      assert actor == c.trust.id and person == c.grace.id
    end

    # D-129: what it deployed comes from the run GitHub's token named, as the exchange checked it;
    # a commit or ref the pipeline sends is not taken instead.
    @tag evidence: "D-129"
    test "a candidate it deploys is named by its exchange's run, not by what it sends", c do
      {_conn, name} = ephemeral(c)

      conn =
        build_conn()
        |> as(c.credential)
        |> post(
          "/api/v1/deployments?" <>
            URI.encode_query(%{
              environment: name,
              image: @image,
              commit: String.duplicate("b", 40),
              # Outside a stated ref's form: not taken, so not refused either.
              ref: "refs/tags/~v9.9.9"
            }),
          File.read!(@v2)
        )

      assert %{"deployment" => id, "source" => source} = json_response(conn, 201)

      assert source == %{
               "kind" => "github_run",
               "repository" => "EmpoweredHouse/ledger",
               "ref" => "refs/heads/main",
               "commit" => String.duplicate("a", 40),
               "event" => "push",
               "run_id" => 40_001,
               "run_attempt" => 1
             }

      assert Repo.get!(Deployment, id).source == source

      # A credential from another exchange carries that one's run, not this one's.
      other =
        credential(c, %{"ref" => "refs/heads/main", "event_name" => "push", "run_id" => "40002"})

      again =
        build_conn()
        |> as(other)
        |> post(
          "/api/v1/deployments?" <> URI.encode_query(%{environment: name, image: @image}),
          File.read!(@v2)
        )

      assert %{"source" => %{"run_id" => 40_002}} = json_response(again, 201)
    end

    test "it says what this EHOS offers", c do
      assert build_conn() |> as(c.credential) |> get(~p"/api/v1") |> json_response(200)
    end

    test "production is refused it, deployed to, read or removed", c do
      production = c.production.name

      assert json_response(deploy(c, production), 404)

      read = build_conn() |> as(c.credential) |> get(~p"/api/v1/environments/#{production}")
      assert json_response(read, 404)

      history =
        build_conn()
        |> as(c.credential)
        |> get(
          ~p"/api/v1/applications/#{c.application.name}/environments/#{production}/deployments"
        )

      assert json_response(history, 404)

      removed =
        build_conn()
        |> as(c.credential)
        |> delete(~p"/api/v1/environments/#{production}?confirm=#{production}")

      assert json_response(removed, 404)
      assert Repo.get!(Environment, c.production.id).removed_at == nil
    end

    test "another application's ephemeral environment is refused it", c do
      other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "other7"))
      other = Repo.get!(Ehos.Applications.Application, other.application_id)

      conn =
        build_conn()
        |> as(c.credential)
        |> post(~p"/api/v1/environments", %{
          name: "pr-other",
          type: "ephemeral",
          application: other.name,
          template: c.template
        })

      assert json_response(conn, 403)

      production =
        build_conn()
        |> as(c.credential)
        |> post(~p"/api/v1/environments", %{name: "prod-2", type: "production"})

      assert json_response(production, 403)
    end
  end

  # D-237, outcome 3: a pipeline of EmpoweredHouse/ledger deploys only the images of its own
  # repository on ghcr.io, by the repository GitHub's token named, lowercased.
  describe "the image it deploys" do
    @digest "@sha256:" <> String.duplicate("a", 64)

    defp deploy_image(c, environment, image) do
      build_conn()
      |> as(c.credential)
      |> post(
        "/api/v1/deployments?" <> URI.encode_query(%{environment: environment, image: image}),
        File.read!(@v2)
      )
    end

    defp deploy_refusals(environment),
      do:
        Repo.all(
          from e in Event,
            where:
              e.action == "deployment.deploy" and e.outcome == :refused and
                fragment("?->>'environment' = ?", e.details, ^environment),
            select: {e.reason, e.details},
            order_by: fragment("?->>'image'", e.details)
        )
        |> Enum.map(fn {reason, details} -> {reason, Map.delete(details, "on_behalf_of")} end)

    @tag evidence: "D-237"
    test "is deployed under the path of its repository, or under that path after a slash", c do
      {conn, name} = ephemeral(c)
      json_response(conn, 201)

      for image <- ["ghcr.io/empoweredhouse/ledger", "ghcr.io/empoweredhouse/ledger/worker"] do
        assert %{"deployment" => id} = json_response(deploy_image(c, name, image <> @digest), 201)
        assert Repo.get!(Deployment, id).image == image <> @digest
      end
    end

    @tag evidence: "D-237"
    test "is refused, and recorded, outside the path of its repository, naming that path", c do
      {conn, name} = ephemeral(c)
      json_response(conn, 201)

      images = [
        "ghcr.io/empoweredhouse/ledger-x",
        "ghcr.io/empoweredhouse/ledgerx",
        "ghcr.io/empoweredhouse/other"
      ]

      for image <- images do
        assert json_response(deploy_image(c, name, image <> @digest), 422) == %{
                 "error" => "image_not_allowed",
                 "message" =>
                   "This pipeline can register or deploy only images under " <>
                     "ghcr.io/empoweredhouse/ledger, the path of the repository it runs in. " <>
                     "Push the image under that path, or ask a person who can deploy the " <>
                     "application to deploy it."
               }
      end

      assert Repo.all(Deployment) == []

      assert deploy_refusals(name) ==
               for(
                 image <- images,
                 do:
                   {"image_not_allowed",
                    %{
                      "environment" => name,
                      "image" => image <> @digest,
                      "allowed_repository" => "ghcr.io/empoweredhouse/ledger"
                    }}
               )
    end

    @tag evidence: "D-237"
    test "on another registry the installation allows is not narrowed", c do
      {conn, name} = ephemeral(c)
      json_response(conn, 201)
      image = "registry.example.com/team/other" <> @digest

      assert %{"deployment" => id} = json_response(deploy_image(c, name, image), 201)
      assert Repo.get!(Deployment, id).image == image
    end

    # A credential whose exchange is not found names no repository to narrow to, and deploys
    # nothing, as a registration with it registers nothing.
    @tag evidence: "D-237"
    test "is refused, and recorded, when the credential's exchange is not found", c do
      {conn, name} = ephemeral(c)
      json_response(conn, 201)
      identity = %{Repo.get!(DeploymentIdentity, c.trust.id) | on_behalf_of: c.grace}
      scope = Scope.deployment_identity(identity, c.grace)
      environment = Repo.get_by!(Environment, name: name)
      image = "ghcr.io/empoweredhouse/ledger" <> @digest
      deploy = &Ehos.Deployments.deploy(scope, environment, image, File.read!(@v2), &1)

      assert deploy.(credential_jti: Ecto.UUID.generate()) == {:error, :forbidden}
      assert Repo.all(Deployment) == []
      assert deploy_refusals(name) == [{"forbidden", %{"environment" => name}}]

      # The same scope, with a credential whose exchange is found, deploys there: the refusal
      # above was the exchange's, not the scope's reach.
      jti = Ecto.UUID.generate()

      Repo.insert!(%Event{
        via: :api,
        action: "deployment_identity.exchange",
        outcome: :allowed,
        subject_id: c.trust.id,
        details: %{"credential_jti" => jti, "repository" => "EmpoweredHouse/ledger"}
      })

      assert {:ok, %Deployment{}} = deploy.(credential_jti: jti)
    end

    @tag evidence: "D-237"
    test "from a build a person registered is narrowed too", c do
      {conn, name} = ephemeral(c)
      json_response(conn, 201)
      image = "ghcr.io/empoweredhouse/other" <> @digest

      build =
        Repo.insert!(%Build{
          application_id: c.application.id,
          image: image,
          image_digest: "sha256:" <> String.duplicate("a", 64),
          manifest: File.read!(@v2),
          manifest_digest: "sha256:" <> String.duplicate("d", 64),
          bundle_digest: String.duplicate("e", 64),
          graph_skipped_versions: [],
          stated: %{},
          registered_by_id: c.grace.id,
          registered_at: DateTime.utc_now()
        })

      {:ok, set} = Landscape.read("ledger", [ledger_graph()])
      :ok = Landscape.keep_for_build(build.id, build.application_id, set)
      query = %{environment: name, application: c.application.name, build: build.id}

      conn =
        build_conn()
        |> as(c.credential)
        |> post("/api/v1/deployments?" <> URI.encode_query(query), "")

      assert %{"error" => "image_not_allowed"} = json_response(conn, 422)
      assert Repo.all(Deployment) == []
    end
  end

  describe "everywhere else" do
    test "it is refused with 403, and the refusal names the identity and the person", c do
      for path <- [
            ~p"/api/v1/promotions",
            ~p"/api/v1/applications/#{c.application.name}/promotions",
            ~p"/api/v1/applications/#{c.application.name}/deployment-trusts",
            ~p"/api/v1/applications/#{c.application.name}/environments/#{c.production.name}/secrets",
            ~p"/api/v1/role-bindings",
            ~p"/api/v1/environments",
            ~p"/api/v1/me/roles",
            ~p"/api/v1/github-accounts",
            ~p"/api/v1/environment-templates",
            ~p"/api/v1/resources",
            ~p"/api/v1/audit"
          ] do
        conn = build_conn() |> as(c.credential) |> get(path)
        assert %{"error" => "deployment_identity"} = json_response(conn, 403), path
      end

      assert [row | _] = api_calls(c)
      assert row.outcome == :refused and row.reason == "forbidden"
      assert row.actor_id == c.trust.id
      assert row.details["on_behalf_of"] == c.grace.id
    end

    @tag evidence: "FM-17"
    test "it is refused where a workload's credential is admitted", c do
      conn = build_conn() |> as(c.credential) |> get(~p"/api/v1/people")

      assert json_response(conn, 403) == %{
               "error" => "deployment_identity",
               "message" =>
                 "A pipeline's credential may only make, deploy to and remove its application's ephemeral environments."
             }
    end

    @tag evidence: "FM-17"
    test "a workload's credential is refused on every route it is admitted on", c do
      workload = Ehos.Workloads.ensure!(c.application.id, c.production.id)
      {:ok, %{token: token}} = Credentials.issue_for_workload(workload, "ledger/production")
      production = c.production.name

      for {method, path} <- [
            {:post, ~p"/api/v1/environments"},
            {:get, ~p"/api/v1/environments/#{production}"},
            {:post, ~p"/api/v1/environments/#{production}/extend"},
            {:delete, ~p"/api/v1/environments/#{production}"},
            {:post,
             "/api/v1/deployments?" <> URI.encode_query(%{environment: production, image: @image})},
            {:post,
             "/api/v1/deployments/preview?" <> URI.encode_query(%{environment: production})},
            {:get,
             ~p"/api/v1/applications/#{c.application.name}/environments/#{production}/deployments"}
          ] do
        conn = build_conn() |> as(token) |> dispatch(@endpoint, method, path, "{}")
        assert %{"error" => "workload"} = json_response(conn, 403), "#{method} #{path}"
      end
    end

    test "at /oauth it is no person's", c do
      mock_fetch(%{})

      revoked =
        build_conn()
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> post("/oauth/revoke", URI.encode_query(%{token: c.credential}))

      assert revoked.status in [400, 401]

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer #{c.credential}")
        |> get("/oauth/userinfo")

      assert conn.status == 401
    end
  end

  describe "what it may not see" do
    test "no environment but its application's ephemeral ones has a name to it", c do
      {_conn, own} = ephemeral(c)
      document = File.read!(@v2)

      other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "other7"))
      other = Repo.get!(Ehos.Applications.Application, other.application_id)

      {:ok, others} =
        Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
          "name" => "other-pr-1",
          "application" => other.name,
          "template" => c.template
        })

      answers =
        for name <- [c.production.name, others.name, "nothing-by-this-name"] do
          for {method, path} <- [
                {:get, ~p"/api/v1/environments/#{name}"},
                {:post, ~p"/api/v1/environments/#{name}/extend"},
                {:delete, ~p"/api/v1/environments/#{name}?confirm=#{name}"},
                {:post,
                 "/api/v1/deployments?" <> URI.encode_query(%{environment: name, image: @image})},
                {:post, "/api/v1/deployments/preview?" <> URI.encode_query(%{environment: name})},
                {:get,
                 ~p"/api/v1/applications/#{c.application.name}/environments/#{name}/deployments"}
              ] do
            conn = build_conn() |> as(c.credential) |> dispatch(@endpoint, method, path, document)
            assert conn.status == 404, "#{method} #{path}: #{conn.status}"
            {method, conn.status, Jason.decode!(conn.resp_body)["error"]}
          end
        end

      # Production, another application's and none at all answer alike.
      assert [same, same, same] = answers

      # Its own environment, the same calls answer.
      extended =
        build_conn()
        |> as(c.credential)
        |> post(~p"/api/v1/environments/#{own}/extend", %{expires_in: 7200})

      assert json_response(extended, 200)

      previewed =
        build_conn()
        |> as(c.credential)
        |> post("/api/v1/deployments/preview?" <> URI.encode_query(%{environment: own}), document)

      assert json_response(previewed, 200)
      assert Repo.get!(Environment, c.production.id).removed_at == nil
    end

    # D-121, #597: a pull request's run cannot reach a colleague's preview of another.
    test "a pull request's credential reaches its own preview alone", c do
      own = "#{c.application.name}-pr-7"
      {_conn, colleagues} = ephemeral(c, "#{c.application.name}-pr-8")
      pull_request = credential(c, %{})

      as_pull_request = fn method, path ->
        build_conn() |> as(pull_request) |> dispatch(@endpoint, method, path, File.read!(@v2))
      end

      for {method, path} <- [
            {:get, ~p"/api/v1/environments/#{colleagues}"},
            {:post, ~p"/api/v1/environments/#{colleagues}/extend"},
            {:delete, ~p"/api/v1/environments/#{colleagues}?confirm=#{colleagues}"},
            {:post,
             "/api/v1/deployments?" <> URI.encode_query(%{environment: colleagues, image: @image})},
            {:post,
             "/api/v1/deployments/preview?" <> URI.encode_query(%{environment: colleagues})},
            {:get,
             ~p"/api/v1/applications/#{c.application.name}/environments/#{colleagues}/deployments"}
          ] do
        assert as_pull_request.(method, path).status == 404, "#{method} #{path}"
      end

      assert Repo.get_by!(Environment, name: colleagues).removed_at == nil

      made =
        build_conn()
        |> as(pull_request)
        |> post(~p"/api/v1/environments", %{
          name: "#{c.application.name}-pr-9",
          type: "ephemeral",
          application: c.application.name,
          template: c.template
        })

      assert json_response(made, 422) == %{
               "error" => "name_not_its_own",
               "message" =>
                 "A pipeline can create only environments named <application>-<anything>, such as ledger-pr-12. The pipeline run of a pull request can create only <application>-pr-<number>."
             }

      mine =
        build_conn()
        |> as(pull_request)
        |> post(~p"/api/v1/environments", %{
          name: own,
          type: "ephemeral",
          application: c.application.name,
          template: c.template
        })

      assert %{"environment" => %{"name" => ^own}} = json_response(mine, 201)

      assert %{"deployment" => _id} =
               json_response(
                 as_pull_request.(
                   :post,
                   "/api/v1/deployments?" <> URI.encode_query(%{environment: own, image: @image})
                 ),
                 201
               )

      removed = as_pull_request.(:delete, ~p"/api/v1/environments/#{own}?confirm=#{own}")
      assert removed.status == 200
    end

    # #1042: a build is deployed through the same check of where, D-121's pin included.
    test "a pull request's credential deploys a build to its own preview alone", c do
      own = "#{c.application.name}-pr-7"
      {_conn, colleagues} = ephemeral(c, "#{c.application.name}-pr-8")
      pull_request = credential(c, %{})

      build =
        Repo.insert!(%Build{
          application_id: c.application.id,
          image: @image,
          image_digest: "sha256:" <> String.duplicate("a", 64),
          manifest: File.read!(@v2),
          manifest_digest: "sha256:" <> String.duplicate("d", 64),
          bundle_digest: String.duplicate("e", 64),
          graph_skipped_versions: [],
          stated: %{},
          registered_by_id: c.grace.id,
          registered_at: DateTime.utc_now()
        })

      {:ok, set} = Landscape.read("ledger", [ledger_graph()])
      :ok = Landscape.keep_for_build(build.id, build.application_id, set)

      by_build = fn environment ->
        query = %{environment: environment, application: c.application.name, build: build.id}

        build_conn()
        |> as(pull_request)
        |> post("/api/v1/deployments?" <> URI.encode_query(query), "")
      end

      # Refused as an environment it cannot see, before the build is sought, and nothing made.
      assert by_build.(colleagues) |> json_response(404) == %{
               "error" => "not_found",
               "message" => "EHOS has no environment named ledger-pr-8. Check the name."
             }

      theirs = Repo.get_by!(Environment, name: colleagues)
      refute Repo.exists?(from d in Deployment, where: d.environment_id == ^theirs.id)

      assert %{"environment" => %{"name" => ^own}} =
               build_conn()
               |> as(pull_request)
               |> post(~p"/api/v1/environments", %{
                 name: own,
                 type: "ephemeral",
                 application: c.application.name,
                 template: c.template
               })
               |> json_response(201)

      assert %{"deployment" => id} = by_build.(own) |> json_response(201)
      assert Repo.get!(Deployment, id).build_id == build.id
    end

    test "it makes only names after its application, so a taken name tells it of no other's", c do
      {conn, _name} = ephemeral(c, c.production.name)

      assert json_response(conn, 422) == %{
               "error" => "name_not_its_own",
               "message" =>
                 "A pipeline can create only environments named <application>-<anything>, such as ledger-pr-12. The pipeline run of a pull request can create only <application>-pr-<number>."
             }

      {conn, _name} = ephemeral(c, "staging")

      assert json_response(conn, 422) == %{
               "error" => "name_not_its_own",
               "message" =>
                 "A pipeline can create only environments named <application>-<anything>, such as ledger-pr-12. The pipeline run of a pull request can create only <application>-pr-<number>."
             }
    end

    test "looping refused credentials write at most 60 rows a minute of their identity, and stay refused",
         c do
      second = credential(c)

      for credential <- [c.credential, second], _ <- 1..40 do
        assert build_conn() |> as(credential) |> get(~p"/api/v1/promotions") |> json_response(403)
      end

      assert length(api_calls(c)) == 60
    end
  end

  describe "checked on each call" do
    defp refused_now(c) do
      {conn, _name} = ephemeral(c)

      assert json_response(conn, 401) == %{
               "error" => "revoked",
               "message" =>
                 "This pipeline's credential no longer holds: its trust was removed, or the person it acts for was disabled, unlinked from the GitHub account, or lost ehos.application.deploy."
             }

      assert Enum.any?(api_calls(c), &(&1.reason == "revoked"))
    end

    test "after its trust is removed", c do
      {:ok, _} = DeploymentIdentities.untrust(c.admin, c.application.name, c.trust.id)
      refused_now(c)
    end

    test "after its person is disabled", c do
      Repo.update_all(from(p in Ehos.Accounts.Person, where: p.id == ^c.grace.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )

      refused_now(c)
    end

    test "after its person's GitHub account is unlinked", c do
      Repo.update_all(from(g in GitHubAccount, where: g.id == ^c.link.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      refused_now(c)
    end

    test "after its person loses ehos.application.deploy", c do
      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^c.grace.id and b.role == "ehos.application_administrator"
      )

      refused_now(c)
    end
  end

  test "the person a candidate it deployed is attributed to may not approve its promotion", c do
    {_conn, name} = ephemeral(c)
    %{"deployment" => id} = json_response(deploy(c, name), 201)
    Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [state: :active])

    requester = person_fixture()
    bind_role(requester, "ehos.application_administrator", {:application, c.application.id})

    {:ok, promotion} =
      Promotions.request(Scope.for_person(requester), c.application.name, id, c.production.name)

    assert Promotions.approve(Scope.for_person(c.grace), promotion.id) == {:error, :self_approval}
  end

  describe "Ehos.Authority, the second lock" do
    setup c do
      identity = %{Repo.get!(DeploymentIdentity, c.trust.id) | on_behalf_of: c.grace}
      %{identity: identity}
    end

    test "fails closed: nothing in the catalogue but deploying and registering, anywhere", c do
      for %{name: capability} <- Authority.catalogue(),
          capability not in ["ehos.application.deploy", "ehos.application.register"],
          scope <- [
            :platform,
            {:application, c.application.id},
            {:application, c.application.id, c.production.id}
          ] do
        refute Authority.allowed?(c.identity, capability, scope),
               "#{capability} at #{inspect(scope)}"
      end
    end

    test "never production, never the whole platform, never another application", c do
      for capability <- ["ehos.application.deploy", "ehos.application.register"] do
        refute Authority.allowed?(c.identity, capability, :platform)

        refute Authority.allowed?(
                 c.identity,
                 capability,
                 {:application, c.application.id, c.production.id}
               )

        refute Authority.allowed?(c.identity, capability, {:application, Ecto.UUID.generate()})
      end

      assert Authority.allowed?(
               c.identity,
               "ehos.application.deploy",
               {:application, c.application.id}
             )
    end

    # D-121: held in the domain too, not only where the API finds an environment by its name.
    test "a pull request's credential extends and removes no other preview, however it is given one",
         c do
      {:ok, colleagues} =
        Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
          "name" => "#{c.application.name}-pr-8",
          "application" => c.application.name,
          "template" => c.template
        })

      pinned =
        Scope.deployment_identity(%{c.identity | reaches: "#{c.application.name}-pr-7"}, c.grace)

      assert Environments.extend(pinned, colleagues, 3600) == {:error, :not_found}

      assert Ehos.EnvironmentLifecycle.remove(pinned, colleagues, colleagues.name) ==
               {:error, :not_found}

      assert Repo.reload!(colleagues).removed_at == nil

      refute Authority.allowed?(
               %{c.identity | reaches: "#{c.application.name}-pr-7"},
               "ehos.application.deploy",
               {:application, c.application.id, colleagues.id}
             )
    end

    test "a check that reads only the scope's person refuses it", c do
      scope = Scope.deployment_identity(c.identity, c.grace)
      assert is_nil(scope.person)

      refute Authority.allowed?(
               scope.person,
               "ehos.application.deploy",
               {:application, c.application.id}
             )
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(Ehos.SignIn.ClientsMock, :fetch, &Map.fetch(clients, &1))

  defp mock_delete_environment,
    do: stub(Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
end
