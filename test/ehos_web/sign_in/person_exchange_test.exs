defmodule EhosWeb.SignIn.PersonExchangeTest do
  # D-112: an application's workload exchanges a person's credential, which its sign-in got, for
  # one to grant a role through it. Clients come from Ehos.SignIn.ClientsMock, stubbed in this
  # test's process, which the endpoint runs in.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import EhosWeb.SignInFlow
  import Ehos.RateLimits
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock}
  alias Ehos.Workloads
  alias EhosWeb.Plugs.APIAuth

  @moduletag evidence: "D-112"

  @exchange "urn:ietf:params:oauth:grant-type:token-exchange"
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})

    # office's accountant may grant its client.
    ruled =
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.client",
              "label" => "Klient",
              "capabilities" => ["office.open_month"]
            }
          ]
      end)
      |> put_in(["roles", Access.at(0), "may_grant"], ["office.client"])
      |> as_v5()

    version = submit_manifest!(administrator, ruled)
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Application, version.application_id)

    own = "#{application.name}/#{production.name}"
    own_address = "https://#{application.name}.#{production.name}.ehos.test"

    key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    client = %Client{
      client_id: own,
      redirect_uri: own_address <> "/auth/ehos/callback",
      post_logout_redirect_uri: own_address <> "/",
      jwks: %{"keys" => [Map.put(public, "alg", "Ed25519")]},
      own: own,
      resources: %{own_address => own}
    }

    mock_fetch(%{own => client})

    scope = {:application, application.id, production.id}
    grace = person_fixture()
    bind_role(grace, "office.accountant", scope)
    clara = person_fixture()
    bind_role(clara, "office.client", scope)

    %{
      client: client,
      key: key,
      grace: grace,
      clara: clara,
      own: own,
      application: application,
      production: production,
      admin: admin
    }
  end

  defp exchange_params(context, subject_token, extra \\ %{}) do
    context
    |> client_auth()
    |> Map.merge(%{
      "grant_type" => @exchange,
      "subject_token" => subject_token,
      "subject_token_type" => @access_token,
      "audience" => "ehos"
    })
    |> Map.merge(extra)
  end

  defp subject_token(context, person), do: signed_in(context, person)["access_token"]

  defp rows(outcome) do
    Repo.all(
      from e in Event,
        where: e.action == "credential.exchange" and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  defp workload(context), do: Workloads.ensure!(context.application.id, context.production.id)

  describe "the exchange" do
    test "issues a credential for EHOS naming the person and the workload, for a minute at most",
         context do
      subject = subject_token(context, context.grace)
      {:ok, subject_claims} = Joken.peek_claims(subject)

      body = context |> exchange_params(subject) |> token() |> json_response(200)

      assert %{"issued_token_type" => @access_token, "token_type" => "Bearer"} = body
      assert body["expires_in"] in 1..Credentials.grant_lifetime_seconds()

      {:ok, claims} = Credentials.verify(body["access_token"], "ehos")
      workload = workload(context)

      assert claims["sub"] == context.grace.id
      assert claims["act"] == %{"sub" => workload.id}
      assert claims["client_id"] == context.own
      assert claims["cap"] == []
      assert claims["exp"] - claims["iat"] <= Credentials.grant_lifetime_seconds()
      assert claims["exp"] <= subject_claims["exp"]

      assert [row] = rows(:allowed)
      assert row.actor_id == context.grace.id
      assert row.subject_id == context.grace.id
      assert row.application_id == context.application.id
      assert row.environment_id == context.production.id
      assert row.details["workload"] == workload.id
      assert row.details["client_id"] == context.own
      assert row.details["credential_jti"] == claims["jti"]
    end

    test "is refused, recorded, to a person whose roles there carry no grant rule", context do
      subject = subject_token(context, context.clara)

      assert context |> exchange_params(subject) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "no_grant_rule", actor_id: actor}] = rows(:refused)
      assert actor == context.clara.id
    end

    # D-161, rule 5: the exchange reads the rule only from roles bound by hand. Only an ephemeral
    # environment gets a template's role binding; the read does not ask the environment's type, so
    # the row is put in this test's production one.
    @tag evidence: "D-161"
    test "is refused, recorded, to a person whose granting role there came from an environment template",
         context do
      {:ok, template} =
        Templates.create(context.admin, %{
          "name" => "previews-#{System.unique_integer([:positive])}"
        })

      ada = person_fixture()

      Repo.insert!(%RoleBinding{
        principal_id: ada.id,
        role: "office.accountant",
        application_id: context.application.id,
        environment_id: context.production.id,
        granted_by_id: context.admin.person.id,
        from_template_id: template.id
      })

      subject = subject_token(context, ada)

      assert context |> exchange_params(subject) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "no_grant_rule", actor_id: actor}] = rows(:refused)
      assert actor == ada.id
    end

    test "is refused, recorded, to a person disabled since they signed in", context do
      subject = subject_token(context, context.grace)
      {:ok, _} = Accounts.disable_person(context.admin, context.grace)

      assert context |> exchange_params(subject) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "disabled"}] = rows(:refused)
    end

    test "is refused, recorded as the workload's, for a credential its sign-in did not get",
         context do
      # The person's credential for this application, as another client's sign-in got it (D-70).
      {:ok, another_clients} =
        Credentials.issue_for_client(context.grace, context.own, "pages/elsewhere", ["openid"])

      # #2158: the console's, which names its own client, `console`.
      Ehos.Authority.bind_member(context.grace)

      {:ok, consoles} =
        Credentials.issue(
          Scope.api(context.grace),
          {:application, context.application.id, context.production.id}
        )

      workload = workload(context)

      for token <- [another_clients.token, consoles.token, "not-a-credential"] do
        assert context |> exchange_params(token) |> token() |> json_response(400) == %{
                 "error" => "invalid_grant",
                 "error_description" => "the credential cannot be exchanged"
               }
      end

      assert [another, console, malformed] = rows(:refused)
      assert another.reason == "another_client" and another.actor_id == workload.id
      assert console.reason == "another_client" and console.actor_id == workload.id
      assert malformed.reason == "malformed" and malformed.actor_id == workload.id
    end

    test "is refused for an expired credential", context do
      subject = subject_token(context, context.grace)
      {:ok, claims} = Joken.peek_claims(subject)
      %{current: %{signer: signer}} = Credentials.Keys.get()

      {:ok, expired, _} =
        Joken.encode_and_sign(%{claims | "exp" => System.os_time(:second) - 1}, signer)

      assert context |> exchange_params(expired) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "expired"}] = rows(:refused)
    end

    test "is refused for a credential with less than five seconds left", context do
      subject = subject_token(context, context.grace)
      {:ok, claims} = Joken.peek_claims(subject)
      %{current: %{signer: signer}} = Credentials.Keys.get()

      {:ok, ending, _} =
        Joken.encode_and_sign(%{claims | "exp" => System.os_time(:second) + 3}, signer)

      assert context |> exchange_params(ending) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "expired", actor_id: actor}] = rows(:refused)
      assert actor == context.grace.id
    end

    # D-EI: a recipient's credential is for the `ei` role's address, never the client's own.
    test "is refused, recorded as the workload's, for a recipient's credential of the ei role",
         context do
      Ehos.EiRecipientsFixtures.stub_ei_address()
      file = Ehos.EiRecipientsFixtures.ei_recipient_fixture(context.admin)
      client_id = "recipient:" <> file.recipient_id

      {:ok, issued} =
        Credentials.issue_for_recipient(
          %{id: file.recipient_id},
          client_id,
          file.private_jwk["kid"],
          Ehos.EiRecipientsFixtures.ei_address()
        )

      assert context |> exchange_params(issued.token) |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the credential cannot be exchanged"
             }

      assert [%{reason: "wrong_audience", actor_id: actor}] = rows(:refused)
      assert actor == workload(context).id
    end

    test "answers a malformed request before any check, and records nothing", context do
      subject = subject_token(context, context.grace)

      for {extra, error} <- [
            {%{"audience" => "office"}, "invalid_target"},
            {%{"scope" => "openid"}, "invalid_scope"},
            {%{"resource" => "https://elsewhere"}, "invalid_target"},
            {%{"requested_token_type" => "urn:ietf:params:oauth:token-type:id_token"},
             "invalid_request"},
            {%{"actor_token" => subject}, "invalid_request"}
          ] do
        assert %{"error" => ^error} =
                 context |> exchange_params(subject, extra) |> token() |> json_response(400),
               inspect(extra)
      end

      assert rows(:refused) == []
    end

    test "is refused to a request with no client authentication, and to the terminal", context do
      subject = subject_token(context, context.grace)

      unauthenticated =
        context
        |> exchange_params(subject)
        |> Map.drop(["client_assertion", "client_assertion_type"])

      assert unauthenticated |> token() |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "private_key_jwt is required"
             }

      terminal = Map.put(unauthenticated, "client_id", Client.terminal_id())

      assert terminal |> token() |> json_response(400) == %{
               "error" => "unauthorized_client",
               "error_description" => "the terminal exchanges no credential"
             }

      assert rows(:refused) == []
    end
  end

  describe "the token endpoint's limit" do
    # #777: an exchange naming a person is counted against that person through the client, at 60 a
    # minute, then against all of the client's persons together, at ten times that; any other
    # request against the client's own 60.
    test "one person's exchanges spend their own allowance, not their client's", context do
      own = context.own
      clara = subject_token(context, context.clara)
      grace = subject_token(context, context.grace)
      claras = "token:exchange:#{own}:#{context.clara.id}"
      graces = "token:exchange:#{own}:#{context.grace.id}"
      ceiling = "token:exchange:#{own}"
      stub_hits(%{claras => {:deny, 30_000}})

      assert context |> exchange_params(clara) |> token() |> json_response(429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }

      # Refused by the limit before anything is checked: no row, and past her own allowance,
      # nothing counted against the ceiling.
      assert rows(:refused) == []
      assert_received {:hit, ^claras, 60_000, 60, 1}
      refute_received {:hit, ^ceiling, _window_ms, _limit, _increment}

      # Another person through the same client still exchanges, counted as theirs and against the
      # ceiling, never against the client's own allowance.
      assert context |> exchange_params(grace) |> token() |> json_response(200)
      assert_received {:hit, ^graces, 60_000, 60, 1}
      assert_received {:hit, ^ceiling, 60_000, 600, 1}
      refute_received {:hit, "token:" <> ^own, _window_ms, _limit, _increment}

      # And the client still takes its own credential to read the people.
      client = %{
        context.client
        | grant_types: ["client_credentials"],
          workload: {context.application.id, context.production.id}
      }

      mock_fetch(%{own => client})

      assert context
             |> client_auth()
             |> Map.put("grant_type", "client_credentials")
             |> token()
             |> json_response(200)

      assert_received {:hit, "token:" <> ^own, 60_000, 60, 1}
    end

    test "a subject token that does not verify as this client's is counted against the client",
         context do
      own = context.own
      # The person's credential for this application, as another client's sign-in got it (D-70).
      {:ok, another_clients} =
        Credentials.issue_for_client(context.grace, own, "pages/elsewhere", ["openid"])

      stub_hits()

      for token <- [another_clients.token, "not-a-credential"] do
        assert context |> exchange_params(token) |> token() |> json_response(400) == %{
                 "error" => "invalid_grant",
                 "error_description" => "the credential cannot be exchanged"
               }

        assert_received {:hit, "token:" <> ^own, 60_000, 60, 1}
      end

      stub_hits(%{"token:#{own}" => {:deny, 30_000}})

      for token <- [another_clients.token, "not-a-credential"] do
        assert context |> exchange_params(token) |> token() |> json_response(429) == %{
                 "error" => "slow_down",
                 "error_description" => "too many token requests"
               }

        assert_received {:hit, "token:" <> ^own, 60_000, 60, 1}
      end

      # A person's exchange is not counted there.
      stub_hits()
      grace = subject_token(context, context.grace)
      assert context |> exchange_params(grace) |> token() |> json_response(200)
      refute_received {:hit, "token:" <> ^own, _window_ms, _limit, _increment}
    end

    test "all of one client's persons together are taken ten times one person's", context do
      grace = subject_token(context, context.grace)
      stub_hits(%{"token:exchange:#{context.own}" => {:deny, 30_000}})

      conn = context |> exchange_params(grace) |> token()
      assert Plug.Conn.get_resp_header(conn, "retry-after") == ["30"]

      assert json_response(conn, 429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }

      # Refused before anything is checked: no row.
      assert rows(:refused) == []
      assert rows(:allowed) == []
    end
  end

  describe "on EHOS's API" do
    defp exchanged(context) do
      subject = subject_token(context, context.grace)

      context
      |> exchange_params(subject)
      |> token()
      |> json_response(200)
      |> Map.fetch!("access_token")
    end

    test "is refused, recorded, on a route that grants nothing", context do
      credential = exchanged(context)

      for path <- [
            ~p"/api/v1/people",
            ~p"/api/v1/role-bindings",
            ~p"/api/v1/applications/#{context.application.name}/versions"
          ] do
        assert %{"error" => "presented"} =
                 build_conn()
                 |> put_req_header("authorization", "Bearer " <> credential)
                 |> get(path)
                 |> json_response(403),
               path
      end

      refusals =
        Repo.all(from e in Event, where: e.action == "api.call" and e.outcome == :refused)

      assert length(refusals) == 3
      assert Enum.all?(refusals, &(&1.actor_id == context.grace.id))
      assert Enum.all?(refusals, &(&1.details["workload"] == workload(context).id))
    end

    test "a disabled person's refusal names the workload", context do
      credential = exchanged(context)
      {:ok, _} = Accounts.disable_person(context.admin, context.grace)

      assert build_conn()
             |> put_req_header("authorization", "Bearer " <> credential)
             |> get(~p"/api/v1/people")
             |> json_response(401) == %{
               "error" => "disabled",
               "message" =>
                 "Your account is disabled. Ask someone who manages people to enable it."
             }

      assert [refusal] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "api.call" and e.outcome == :refused and e.reason == "disabled"
               )

      assert refusal.actor_id == context.grace.id
      assert refusal.details["workload"] == workload(context).id
    end

    test "at most 60 refusals a minute of one credential are rows", context do
      credential = exchanged(context)

      for _call <- 1..61 do
        assert build_conn()
               |> put_req_header("authorization", "Bearer " <> credential)
               |> get(~p"/api/v1/people")
               |> json_response(403)
      end

      assert Repo.aggregate(
               from(e in Event, where: e.action == "api.call" and e.outcome == :refused),
               :count
             ) == 60
    end

    test "a presented scope reads nobody, as the person or as the workload", context do
      scope = Scope.presented(context.grace, workload(context))
      bind_role(context.grace, "ehos.people.read")

      assert Accounts.list_people(scope) == {:error, :forbidden}
    end

    test "is admitted by a pipeline that grants, with the person and the workload", context do
      credential = exchanged(context)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> credential)
        |> APIAuth.call(APIAuth.init(grants: true))

      refute conn.halted
      assert %Scope{person: person, workload: workload} = conn.assigns.current_scope
      assert person.id == context.grace.id
      assert workload.id == workload(context).id
    end

    test "a person's own credential for EHOS is never taken for an exchanged one", context do
      Ehos.Authority.bind_member(context.grace)
      {:ok, own} = Credentials.issue(Scope.api(context.grace), :ehos)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> own.token)
        |> APIAuth.call(APIAuth.init(grants: true))

      assert %Scope{person: person, workload: nil} = conn.assigns.current_scope
      assert person.id == context.grace.id
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))
end
