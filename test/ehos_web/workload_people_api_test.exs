defmodule EhosWeb.WorkloadPeopleAPITest do
  # D-81's Confirmation, through the endpoints: an application's workload takes a credential of its
  # own with the client credentials grant, proving the key the operator reported, and reads the
  # people with it while a people manager's agreement holds; each refusal is recorded, and the
  # credential reaches nothing else of EHOS's API.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.RateLimits
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments.Environment
  alias Ehos.Operator.Workload, as: OperatorWorkload
  alias Ehos.People
  alias Ehos.People.Agreements
  alias Ehos.Repo
  alias Ehos.SignIn.{ClientsImpl, ClientsMock, Token}
  alias Ehos.Workloads

  @moduletag evidence: "D-81"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_deploy()

    mock_fetch_from_deployments()

    {private, public} = key()
    deployment = deploy(admin, target, people: true, sign_in: false)
    reconcile(deployment, public)
    ledger = Repo.preload(deployment, :application).application

    %{
      conn: conn,
      admin: admin,
      target: target,
      ledger: ledger,
      private: private,
      public: public,
      client_id: "ledger/#{target.name}"
    }
  end

  defp deploy(admin, environment, opts) do
    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> then(&if(opts[:people], do: put_in(&1, ["needs", "people"], "read"), else: &1))
      |> then(&if(opts[:sign_in], do: Map.put(&1, "sign_in", %{}), else: &1))
      |> then(&if(opts[:mail], do: mailing(&1, opts[:mail]), else: &1))
      |> Jason.encode!()

    image = Keyword.get(opts, :image, @image)
    {:ok, deployment} = Deployments.deploy(admin, environment, image, document)
    deployment
  end

  # D-140: an ehos.manifest/v7 that asks to send mail.
  defp mailing(document, mail) do
    document
    |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
    |> put_in(["needs", "mail"], mail)
  end

  # A key as the operator makes it: its private JWK, and the public half it reports.
  defp key do
    {:ok, workload} =
      OperatorWorkload.from_deployment(%{
        "spec" => %{
          "application" => "ledger",
          "environment" => "production",
          "image" => @image,
          "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
          "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"},
          "people" => "read"
        }
      })

    json = OperatorWorkload.sign_in_key(workload)["stringData"]["client.jwk"]
    {:ok, public} = OperatorWorkload.public_key(json)
    {Jason.decode!(json), public}
  end

  # The operator's status: available, running its digest, with the key; the poller makes it active.
  defp reconcile(%Deployment{} = deployment, public) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "clientKey" => public,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp assertion(c, jwk \\ nil) do
    claims = %{
      "iss" => c.client_id,
      "sub" => c.client_id,
      "aud" => Credentials.issuer() <> Token.path(),
      "jti" => Ecto.UUID.generate(),
      "iat" => System.os_time(:second),
      "exp" => System.os_time(:second) + 60
    }

    jwk = jwk || c.private

    {_modules, token} =
      jwk
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(%{"alg" => "Ed25519", "kid" => jwk["kid"]}, claims)
      |> JOSE.JWS.compact()

    token
  end

  defp token_request(c, extra \\ %{}) do
    form =
      Map.merge(
        %{
          "grant_type" => "client_credentials",
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion(c)
        },
        extra
      )

    c.conn
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(~p"/oauth/token", URI.encode_query(form))
  end

  defp credential(c) do
    body = c |> token_request() |> json_response(200)
    body["access_token"]
  end

  defp api(_c, token, method, path, body \\ nil) do
    conn = put_req_header(build_conn(), "authorization", "Bearer #{token}")

    case method do
      :get -> get(conn, path)
      :post -> post(conn, path, body || %{})
      :patch -> patch(conn, path, body || %{})
    end
  end

  defp agree(c), do: Agreements.agree(c.admin, c.ledger.id, c.target.id)

  defp events(action, outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  describe "the client credentials grant" do
    test "gives the workload a credential of its own for EHOS, and nothing more", c do
      body = c |> token_request() |> json_response(200)

      assert Map.keys(body) |> Enum.sort() == ["access_token", "expires_in", "token_type"]
      assert {body["token_type"], body["expires_in"]} == {"Bearer", 600}

      {:ok, claims} = Credentials.verify(body["access_token"], "ehos")
      workload = Workloads.get(c.ledger.id, c.target.id)
      assert {claims["sub"], claims["cap"], claims["client_id"]} == {workload.id, [], c.client_id}

      assert [event] = events("credential.issue", :allowed)
      assert {event.actor_id, event.subject_id} == {workload.id, workload.id}
      assert {event.application_id, event.environment_id} == {c.ledger.id, c.target.id}
    end

    test "takes EHOS's issuer as its resource, and refuses any other and any scope", c do
      assert c |> token_request(%{"resource" => Credentials.issuer()}) |> json_response(200)

      assert c
             |> token_request(%{"resource" => "https://ledger.example"})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "the only resource is EHOS's issuer"
             }

      assert c |> token_request(%{"scope" => "openid"}) |> json_response(400) == %{
               "error" => "invalid_scope",
               "error_description" => "client_credentials takes no scope"
             }
    end

    test "refuses a client that cannot prove its key", c do
      {other, _public} = key()
      form = %{"client_assertion" => assertion(c, other)}

      assert c |> token_request(form) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    test "refuses a client whose active deployment no longer asks for the people", c do
      later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
      deployment = deploy(c.admin, c.target, people: false, sign_in: true, image: later)
      reconcile(deployment, c.public)

      assert c |> token_request() |> json_response(400) == %{
               "error" => "unauthorized_client",
               "error_description" => "this client may not use client_credentials"
             }
    end

    test "is the only grant a client that signs nobody in may use, and it is no client of sign-in",
         c do
      for grant <- ["authorization_code", "refresh_token"] do
        assert %{"error" => "unauthorized_client"} =
                 c |> token_request(%{"grant_type" => grant}) |> json_response(400)
      end

      # Its own address, as it would be if it signed people in: still no client of sign-in.
      callback = Deployments.web_address("ledger", c.target.name) <> "/auth/ehos/callback"

      conn =
        get(c.conn, ~p"/oauth/authorize", %{
          "client_id" => c.client_id,
          "response_type" => "code",
          "redirect_uri" => callback,
          "scope" => "openid",
          "code_challenge" => String.duplicate("a", 43),
          "code_challenge_method" => "S256",
          "nonce" => "n"
        })

      assert html_response(conn, 400) =~
               "EHOS does not know the application of this sign-in request"

      # Nor does userinfo tell anything for the workload's own credential, which names no person and
      # is for EHOS, not for an application.
      conn =
        c.conn
        |> put_req_header("authorization", "Bearer #{credential(c)}")
        |> get(~p"/oauth/userinfo")

      assert conn.status == 401
    end

    test "does not count the sign-in grants against a client's limit", c do
      stub_hits(%{"token:#{c.client_id}" => {:deny, 30_000}})

      for _ <- 1..3 do
        assert c |> token_request(%{"grant_type" => "refresh_token"}) |> json_response(400) == %{
                 "error" => "unauthorized_client",
                 "error_description" => "this client may not use refresh_token"
               }
      end

      assert c |> token_request() |> json_response(429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }
    end

    test "is limited per client, to 60 requests a minute", c do
      key = "token:#{c.client_id}"
      stub_hits(%{key => {:deny, 30_000}})

      assert c |> token_request() |> json_response(429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }

      assert_received {:hit, ^key, 60_000, 60, 1}
    end
  end

  describe "reading the people" do
    test "is refused before agreement, allowed while agreed, and refused at once after a withdrawal",
         c do
      token = credential(c)

      person = c.admin.person
      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)
      assert c |> api(token, :get, ~p"/api/v1/people/#{person.id}") |> json_response(403)
      assert [_, %{reason: "forbidden", subject_id: subject}] = events("person.read", :refused)
      assert subject == person.id

      {:ok, _} = agree(c)

      assert %{"people" => [_ | _]} =
               c |> api(token, :get, ~p"/api/v1/people") |> json_response(200)

      assert %{"person" => %{"id" => id}} =
               c |> api(token, :get, ~p"/api/v1/people/#{person.id}") |> json_response(200)

      assert id == person.id

      # The credential already issued is refused at its next call.
      {:ok, _} = Agreements.withdraw(c.admin, c.ledger.id, c.target.id)
      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)
      assert c |> api(token, :get, ~p"/api/v1/people/#{person.id}") |> json_response(403)

      workload = Workloads.get(c.ledger.id, c.target.id)
      assert Enum.all?(events("person.read", :refused), &(&1.actor_id == workload.id))
    end

    # D-140: a workload that only sends mail takes a credential with the same grant, and reads
    # nobody with it, even with a people agreement still recorded from an earlier deployment.
    @tag evidence: "D-140"
    test "is refused to a workload that only sends mail, whatever agreement is left", c do
      {:ok, _} = agree(c)
      later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

      mailing =
        deploy(c.admin, c.target,
          people: false,
          mail: %{"level" => "internal"},
          image: later
        )

      reconcile(mailing, c.public)
      token = credential(c)

      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)

      assert c
             |> api(token, :get, ~p"/api/v1/people/#{c.admin.person.id}")
             |> json_response(403)
    end

    # #974: a workload looping on a read it may not make is refused each time, and recorded up to
    # the bound; its refused calls elsewhere are counted apart, and a person's own refused reads are
    # each recorded.
    test "is refused each time, but recorded only up to the bound", c do
      token = credential(c)
      person = c.admin.person
      workload = Workloads.get(c.ledger.id, c.target.id)

      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)
      assert [_] = events("person.read", :refused)

      stub_hits(%{
        "person_read_refused:workload:#{workload.id}" => {:deny, 30_000},
        "api_refused:workload:#{workload.id}" => {:deny, 30_000}
      })

      for path <- [~p"/api/v1/people", ~p"/api/v1/people/#{person.id}"] do
        assert c |> api(token, :get, path) |> json_response(403)
      end

      assert [_] = events("person.read", :refused)

      # Its calls elsewhere, with any of its credentials, are bounded by the workload.
      for token <- [token, credential(c)],
          do: assert(c |> api(token, :get, ~p"/api/v1/me/roles") |> json_response(403))

      assert events("api.call", :refused) == []

      reader = Scope.for_person(person_fixture())
      for _ <- 1..3, do: assert(People.read_person(reader, person.id) == {:error, :forbidden})
      assert length(events("person.read", :refused)) == 4
    end

    test "reads them at the old paths too, through 0.5, and is refused elsewhere there", c do
      token = credential(c)
      {:ok, _} = agree(c)

      conn = api(c, token, :get, "/api/people")
      assert %{"people" => [_ | _]} = json_response(conn, 200)
      assert get_resp_header(conn, "deprecation") != []

      assert c |> api(token, :get, "/api/people/#{c.admin.person.id}") |> json_response(200)

      assert c
             |> api(token, :post, "/api/people", %{email: "x@example.com"})
             |> json_response(403)
    end

    test "may ask what this EHOS is, as any client of its API", c do
      token = credential(c)

      assert %{"component" => "ehos"} = c |> api(token, :get, ~p"/api/v1") |> json_response(200)
    end

    test "never lists the disabled, which only a manager may ask for", c do
      {:ok, _} = agree(c)
      token = credential(c)

      assert c |> api(token, :get, ~p"/api/v1/people?state=disabled") |> json_response(403)
    end

    test "is refused once the environment is removed", c do
      {:ok, _} = agree(c)
      token = credential(c)

      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now()]
      )

      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)
    end

    test "is refused to the workload of another environment", c do
      {:ok, _} = agree(c)

      staging = environment_fixture()
      default_binding_fixture(staging, resource_fixture(serves: :non_production))
      deployment = deploy(c.admin, staging, people: true)
      reconcile(deployment, c.public)
      other = %{c | client_id: "ledger/#{staging.name}"}

      token = credential(other)
      assert c |> api(token, :get, ~p"/api/v1/people") |> json_response(403)
    end
  end

  test "every other call of EHOS's API refuses the workload, and records it", c do
    {:ok, _} = agree(c)
    token = credential(c)
    id = c.admin.person.id

    for {method, path} <- [
          {:post, ~p"/api/v1/people"},
          {:patch, ~p"/api/v1/people/#{id}"},
          {:post, ~p"/api/v1/people/#{id}/disable"},
          {:post, ~p"/api/v1/people/#{id}/enable"},
          {:post, ~p"/api/v1/deployments"},
          {:post, ~p"/api/v1/applications/manifests"},
          {:post, ~p"/api/v1/ehos-yaml/check"},
          {:get, ~p"/api/v1/me/roles"},
          {:get, ~p"/api/v1/me/applications"}
        ] do
      assert %{"error" => "workload", "message" => message} =
               c |> api(token, method, path) |> json_response(403)

      assert message =~ "may only read the people"
    end

    assert length(events("api.call", :refused)) == 9
  end

  # The clients of sign-in are those the deployments make, as in a release.
  defp mock_fetch_from_deployments,
    do: stub(ClientsMock, :fetch, &ClientsImpl.fetch/1)

  defp mock_deploy do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)
  end
end
