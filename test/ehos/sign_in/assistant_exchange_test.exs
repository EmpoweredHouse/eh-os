defmodule Ehos.SignIn.AssistantExchangeTest do
  # D-214: the `mcp` role's exchange of a person's assistant token for a credential to one
  # application, and the person's view of an environment.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  import ExUnit.CaptureLog

  alias Ehos.AssistantFixtures
  alias Ehos.Assistants
  alias Ehos.Audit.Event
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.DataAccess.{ClusterMock, ServiceAccountTokens}
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.SignIn.{AssistantExchange, AssistantSignIns}
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.RefreshToken
  alias EhosContract.Actor
  alias EhosContract.Authorizer
  alias EhosContract.Authorizer.Request
  alias EhosWeb.Internal.Router

  @moduletag evidence: "D-214"

  @inspector "mcp-inspector"
  @read ["ehos.mcp.read"]
  @both ["ehos.mcp.read", "ehos.mcp.write"]
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  setup do
    # The client these tests sign in through, which the chart turns on.
    Hammox.stub(Ehos.SignIn.SettingsMock, :mcp_inspector?, fn -> true end)
    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    scope = Scope.for_person(admin)
    name = "aide#{System.unique_integer([:positive])}"

    caps = %{
      entries: "#{name}.entries",
      flag: "#{name}.flag",
      audited: "#{name}.audited",
      secret: "#{name}.secret",
      unbound: "#{name}.unbound"
    }

    version = submit_manifest!(admin, manifest(name, caps))
    application = Repo.get!(Application, version.application_id)
    staging = environment_fixture(%{type: "ephemeral"})

    production =
      environment_fixture(%{
        name: "production-#{System.unique_integer([:positive])}",
        type: "production"
      })

    for environment <- [staging, production] do
      {:ok, _} = put_in_force(scope, version, environment)
    end

    # The document opens every capability but `secret`, which the application hides.
    opened = [
      {caps.entries, "query"},
      {caps.flag, "command"},
      {caps.audited, "record"},
      {caps.unbound, "query"}
    ]

    document = keep!(application, opened)

    for environment <- [staging, production],
        do: deployment!(application, environment, version, admin, document)

    # An assistant signs in only for a person who may open the console.
    grace = person_fixture()
    bind_role(grace, "ehos.member")
    bind_role(grace, "#{name}.clerk", {:application, application.id, staging.id})
    bind_role(grace, "#{name}.clerk", {:application, application.id, production.id})

    %{
      admin: admin,
      version: version,
      grace: grace,
      application: application,
      staging: staging,
      production: production,
      caps: caps,
      address: Deployments.web_address(application.name, staging.name),
      production_address: Deployments.web_address(application.name, production.name)
    }
  end

  describe "the exchange" do
    test "issues the person's credential to the application, narrowed to what the document opens, naming the client and the role",
         c do
      # #2132: one time for the token's issue and its exchange, so that the credential lives its
      # whole lifetime, however long the test takes between them.
      now = DateTime.utc_now()
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> now end)

      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)

      assert {:ok, body} = exchange(token, c.address)

      assert Map.delete(body, "access_token") == %{
               "issued_token_type" => @access_token,
               "token_type" => "Bearer",
               "expires_in" => 600
             }

      audience = "#{c.application.name}/#{c.staging.name}"
      assert {:ok, claims} = Credentials.verify(body["access_token"], audience)
      assert claims["sub"] == c.grace.id
      assert claims["cap"] == Enum.sort([c.caps.audited, c.caps.entries, c.caps.flag])
      assert claims["client_id"] == @inspector
      assert claims["act"] == %{"sub" => "mcp"}
      refute Map.has_key?(claims, "scope")

      assert [%Event{outcome: :allowed} = row] = rows(c.grace)
      assert row.application_id == c.application.id
      assert row.environment_id == c.staging.id
      assert row.details["client_id"] == @inspector
      assert row.details["capabilities"] == claims["cap"]
      assert row.details["jti"] == claims["jti"]
    end

    test "carries only queries under the read scope", c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      assert {:ok, %{"access_token" => credential}} = exchange(token, c.address)
      assert claims(credential)["cap"] == [c.caps.entries]
    end

    # #2241: a document kept before its labels were read for hidden characters.
    test "carries no capability whose label the view leaves out", c do
      Repo.update_all(
        from(a in Assistants.AssistantDocument, where: a.application_id == ^c.application.id),
        set: [
          document:
            c.application.id
            |> Deployments.assistant_document_in_force(c.staging.id)
            |> update_in(["capabilities"], fn capabilities ->
              Enum.map(capabilities, fn
                %{"capability" => capability} = entry when capability == c.caps.entries ->
                  %{entry | "label" => "Entries\u{E0049}"}

                entry ->
                  entry
              end)
            end)
        ]
      )

      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)

      assert {:ok, %{"access_token" => credential}} = exchange(token, c.address)
      assert claims(credential)["cap"] == Enum.sort([c.caps.audited, c.caps.flag])
    end

    test "a command, and a recording, under the read scope alone are refused by the engine", c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)
      {:ok, %{"access_token" => credential}} = exchange(token, c.address)

      assert engine(credential, :query, c.caps.entries) == :ok
      assert engine(credential, :command, c.caps.flag) == {:error, :missing_capability}
      assert engine(credential, :record, c.caps.audited) == {:error, :missing_capability}
    end

    test "a capability the document hides is refused by the engine, though the person's role grants it",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      {:ok, %{"access_token" => credential}} = exchange(token, c.address)

      assert engine(credential, :command, c.caps.flag) == :ok
      assert engine(credential, :query, c.caps.secret) == {:error, :missing_capability}
    end

    test "a credential exchanged a minute before its assistant token ends ends with it", c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      expires_at = claims(token)["exp"]

      # The assistant token was issued nine minutes ago.
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(expires_at - 60) end)

      assert {:ok, %{"access_token" => credential, "expires_in" => 60}} =
               exchange(token, c.address)

      assert claims(credential)["exp"] == expires_at
    end

    test "a credential never outlives its assistant token, though the clock moves while it is signed",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      expires_at = claims(token)["exp"]

      # Each reading of the clock is a second after the one before.
      readings = :counters.new(1, [])

      Hammox.stub(Ehos.ClockMock, :utc_now, fn ->
        :counters.add(readings, 1, 1)
        DateTime.from_unix!(expires_at - 60 + :counters.get(readings, 1))
      end)

      assert {:ok, %{"access_token" => credential, "expires_in" => expires_in}} =
               exchange(token, c.address)

      assert claims(credential)["exp"] == expires_at
      assert claims(credential)["exp"] == claims(credential)["iat"] + expires_in
    end

    test "an application with no document in force opens nothing, and is refused", c do
      Repo.update_all(from(d in Deployment, where: d.application_id == ^c.application.id),
        set: [assistant_document_id: nil]
      )

      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "no_capability"}] = rows(c.grace)
    end

    test "mcp-inspector is refused in a production environment, another client is not", c do
      {inspector, _sign_in} = assistant_token(c.grace, @both, c.production)
      assert exchange(inspector, c.production_address) == {:error, :invalid_grant}

      assert [%Event{outcome: :refused, reason: "production"} = row] = rows(c.grace)
      assert row.environment_id == c.production.id

      listed = listed_client_fixture()

      {other, _sign_in} = assistant_token(c.grace, @both, c.production, listed.url)

      assert {:ok, _body} = exchange(other, c.production_address)
    end

    @tag evidence: "D-215"
    test "refuses an application's address in another environment than the token's", c do
      listed = listed_client_fixture()
      {other, _sign_in} = assistant_token(c.grace, @both, c.staging, listed.url)

      assert exchange(other, c.production_address) == {:error, :invalid_grant}

      assert [%Event{outcome: :refused, reason: "other_environment"} = row] = rows(c.grace)
      assert row.environment_id == c.production.id
    end

    test "refuses mcp-inspector while the installation turns it off, its sign-in still live, as its view",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      Hammox.stub(Ehos.SignIn.SettingsMock, :mcp_inspector?, fn -> false end)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "client_removed"}] = rows(c.grace)
      assert AssistantExchange.view(%{"subject_token" => token}) == {:error, :invalid_grant}
    end

    @tag evidence: "D-215"
    test "is refused once the environment is removed, and after one of its name is created again",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      remove!(c.staging)

      assert exchange(token, c.address) == {:error, :invalid_grant}

      again = environment_fixture(%{name: c.staging.name})
      {:ok, _} = put_in_force(Scope.for_person(c.admin), c.version, again)

      bind_role(
        c.grace,
        "#{c.application.name}.clerk",
        {:application, c.application.id, again.id}
      )

      assert exchange(token, c.address) == {:error, :invalid_grant}

      assert [%Event{reason: "environment_gone"}, %Event{reason: "environment_gone"}] =
               rows(c.grace)
    end

    test "an ended sign-in is refused", c do
      {token, sign_in} = assistant_token(c.grace, @both, c.staging)
      :ok = SignInSessions.revoke_family(sign_in)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "sign_in_ended"}] = rows(c.grace)
    end

    test "a sign-in past its client's limit is refused, though its refresh token lives", c do
      # `mcp-inspector`'s sign-in lasts a day from when it was made, whatever its token says.
      {token, sign_in} = assistant_token(c.grace, @both, c.staging, @inspector, ago: 2 * 86_400)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert view(token, c.staging.name) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "sign_in_ended"}] = rows(c.grace)
      refute AssistantSignIns.live?(c.grace.id, sign_in)
    end

    test "a sign-in past its last refresh token is refused", c do
      {token, sign_in} = assistant_token(c.grace, @both, c.staging)

      Repo.update_all(from(t in RefreshToken, where: t.family_id == ^sign_in),
        set: [expires_at: Clock.unix_now() - 1]
      )

      assert exchange(token, c.address) == {:error, :invalid_grant}
    end

    test "a person disabled is refused", c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      Repo.update!(Ecto.Changeset.change(c.grace, disabled_at: DateTime.utc_now(:second)))

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "disabled"}] = rows(c.grace)
    end

    test "a person who may no longer open the console is refused the exchange and the view, until they may again",
         c do
      {token, sign_in} = assistant_token(c.grace, @both, c.staging)

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^c.grace.id and b.role == "ehos.member"
      )

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert view(token, c.staging.name) == {:error, :invalid_grant}

      assert [
               %Event{
                 outcome: :refused,
                 reason: "missing_capability",
                 capability: "ehos.console.use"
               }
             ] = rows(c.grace)

      assert AssistantSignIns.live?(c.grace.id, sign_in)

      bind_role(c.grace, "ehos.member")
      assert {:ok, %{"access_token" => _issued}} = exchange(token, c.address)
      assert {:ok, %{"applications" => [_application]}} = view(token, c.staging.name)
    end

    test "an address that is no application's is refused", c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)

      assert exchange(token, "https://nowhere.#{c.staging.name}.ehos.test") ==
               {:error, :invalid_grant}

      assert [%Event{outcome: :refused, reason: "unknown_audience"}] = rows(c.grace)
    end

    test "takes no other credential as its subject, an application's or EHOS's own", c do
      {:ok, ehos} = Credentials.issue(Scope.for_person(c.admin), :ehos)

      {:ok, application} =
        Credentials.issue_for_client(
          c.grace,
          "#{c.application.name}/#{c.staging.name}",
          "#{c.application.name}/#{c.staging.name}",
          ["openid"]
        )

      for subject <- [ehos.token, application.token, "not.a.token"] do
        assert exchange(subject, c.address) == {:error, :invalid_grant}
      end
    end

    test "takes the person, the client and the scope from the subject, never from the request",
         c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      for extra <- [
            %{"scope" => "ehos.mcp.write"},
            %{"audience" => "#{c.application.name}/#{c.staging.name}"},
            %{"actor_token" => token},
            %{"subject_token_type" => "urn:ietf:params:oauth:token-type:id_token"}
          ] do
        params = Map.merge(%{"subject_token" => token, "resource" => c.address}, extra)
        assert AssistantExchange.exchange(params) == {:error, :invalid_request}
      end

      assert AssistantExchange.exchange(%{"subject_token" => token}) ==
               {:error, :invalid_request}
    end

    test "records a refused exchange within D-145's bound of its person and client", c do
      {token, sign_in} = assistant_token(c.grace, @both, c.staging)
      :ok = SignInSessions.revoke_family(sign_in)

      Ehos.RateLimits.stub_hits(%{
        "credential.assistant_exchange_refused_in_decision:person:#{c.grace.id}:client:#{@inspector}" =>
          {:deny, 1_000}
      })

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert rows(c.grace) == []
    end

    test "counts each exchange it grants against its person and client, 120 a minute on each node, as the MCP server's own limit",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      Ehos.RateLimits.stub_hits()

      assert {:ok, _body} = exchange(token, c.address)

      assert_received {:hit, "assistant_exchange.granted:person:" <> _ = key, 60_000, 120, 1}
      assert key == "assistant_exchange.granted:person:#{c.grace.id}:client:#{@inspector}"
    end

    test "refuses an exchange past 120 granted a minute as too many calls, recorded within D-145's bound",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)

      Ehos.RateLimits.stub_hits(%{
        "assistant_exchange.granted:person:#{c.grace.id}:client:#{@inspector}" => {:deny, 1_000}
      })

      assert exchange(token, c.address) == {:error, :too_many_calls}
      assert [%Event{outcome: :refused, reason: "too_many_calls"}] = rows(c.grace)

      assert_received {:hit,
                       "credential.assistant_exchange_refused_in_decision:person:" <> _person, _,
                       _, 1}
    end

    test "the internal listener answers an exchange past the bound 429 too_many_calls", c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      tokens = :"tokens_#{System.unique_integer([:positive])}"
      start_supervised!({ServiceAccountTokens, name: tokens})
      audience = "ehos-governance-internal"
      mcp = "system:serviceaccount:ehos-system:ehos-mcp"

      Hammox.expect(ClusterMock, :review_token, fn _token, ^audience ->
        {:ok, mcp}
      end)

      Ehos.RateLimits.stub_hits(%{
        "assistant_exchange.granted:person:#{c.grace.id}:client:#{@inspector}" => {:deny, 1_000}
      })

      opts = Router.init(audience: audience, mcp_account: mcp, tokens: tokens)
      expiring = %{exp: System.os_time(:second) + 3_600}

      conn =
        :post
        |> Plug.Test.conn(
          "/internal/v1/assistants/exchange",
          JSON.encode!(%{subject_token: token, resource: c.address})
        )
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_req_header(
          "authorization",
          "Bearer e30." <> Base.url_encode64(JSON.encode!(expiring), padding: false) <> ".c2ln"
        )
        |> Router.call(opts)

      assert {conn.status, JSON.decode!(conn.resp_body)} == {429, %{"error" => "too_many_calls"}}
    end

    test "does not count an exchange it refuses for another reason, which keeps its own", c do
      {token, sign_in} = assistant_token(c.grace, @both, c.staging)
      :ok = SignInSessions.revoke_family(sign_in)
      Ehos.RateLimits.stub_hits()

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "sign_in_ended"}] = rows(c.grace)
      refute_received {:hit, "assistant_exchange.granted:" <> _key, _, _, _}
    end
  end

  describe "the person's view" do
    @tag evidence: "D-215"
    test "lists each application of the token's environment with what the exchange would carry, whatever the request names",
         c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      assert {:ok, %{"environment" => environment, "applications" => [view]}} =
               view(token, c.production.name)

      assert environment == c.staging.name

      assert Map.delete(view, "document") == %{
               "application" => c.application.name,
               "environment" => c.staging.name,
               "address" => c.address,
               "audience" => "#{c.application.name}/#{c.staging.name}",
               "capabilities" => [c.caps.entries]
             }

      assert view["document"]["schema"] == "ehos.assistant/v1"
      assert Enum.map(view["document"]["capabilities"], & &1["capability"]) == [c.caps.entries]
      assert [%{"id" => _contract}] = view["document"]["contracts"]
      assert view["document"]["processes"] == []
    end

    # #2241: a document kept before its texts were read for hidden characters.
    test "serves no text of the document in force that holds a character a person does not see",
         c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      Repo.update_all(
        from(a in Assistants.AssistantDocument, where: a.application_id == ^c.application.id),
        set: [
          document:
            c.application.id
            |> Deployments.assistant_document_in_force(c.staging.id)
            |> put_in(["capabilities", Access.at(0), "guidance"], "Use.\u{E0049}\u{E0067}")
            |> put_in(["contracts", Access.at(0), "description"], "Lends \u202Eskoob.")
        ]
      )

      assert {:ok, %{"applications" => [view]}} = view(token, c.staging.name)
      assert [%{"guidance" => nil} = capability] = view["document"]["capabilities"]
      assert capability["capability"] == c.caps.entries
      assert [%{"description" => nil}] = view["document"]["contracts"]
    end

    test "reads as many times for three applications as for one", c do
      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      {{:ok, %{"applications" => [_one]}}, one} =
        Ehos.Queries.made(fn -> view(token, c.staging.name) end)

      bound_application!(c)
      bound_application!(c)

      # Neither of these is listed: one opens nothing to an assistant, one has no version in force.
      bound_application!(c, document: false)
      bound_application!(c, in_force: false)

      {{:ok, %{"applications" => listed}}, three} =
        Ehos.Queries.made(fn -> view(token, c.staging.name) end)

      assert length(listed) == 3
      assert length(three) == length(one)
    end

    test "is refused when it is larger than the MCP server reads, 256 KiB" do
      max = AssistantExchange.max_view_bytes()
      assert max == 262_144

      within = [%{"a" => String.duplicate("a", max - 100)}]
      over = [%{"a" => String.duplicate("a", max)}]

      assert {:ok, json} = AssistantExchange.encoded("staging", within)
      assert Jason.decode!(json) == %{"environment" => "staging", "applications" => within}
      assert AssistantExchange.encoded("staging", over) == {:error, :view_too_large}
    end

    test "is encoded once, as the JSON its bound measured, to the byte" do
      max = AssistantExchange.max_view_bytes()
      envelope = byte_size(~s({"environment":"staging","applications":[]}))
      # Each application takes 8 bytes beside its string, and a comma between two.
      fill = fn bytes -> %{"a" => String.duplicate("a", bytes - 8)} end
      exact = [fill.(1_000), fill.(max - envelope - 1_000 - 1)]

      assert {:ok, json} = AssistantExchange.encoded("staging", exact)
      assert byte_size(json) == max
      assert Jason.decode!(json) == %{"environment" => "staging", "applications" => exact}

      past = [fill.(1_000), fill.(max - envelope - 1_000)]
      assert AssistantExchange.encoded("staging", past) == {:error, :view_too_large}

      assert AssistantExchange.encoded("staging", []) ==
               {:ok, ~s({"environment":"staging","applications":[]})}
    end

    test "stops encoding at the first application that takes it past the bound" do
      max = AssistantExchange.max_view_bytes()
      # A value Jason refuses to encode: reached only if the encoding went on past the bound.
      unencodable = %{"a" => <<0xFF>>}

      assert AssistantExchange.encoded("staging", [
               %{"a" => String.duplicate("a", max)},
               unencodable
             ]) == {:error, :view_too_large}
    end

    test "is refused, and logged, when the applications a person holds open more than 256 KiB",
         c do
      opened = [{c.caps.entries, "query"}]

      {:ok, kept} =
        Assistants.read(AssistantFixtures.bytes(opened), AssistantFixtures.offering(opened))

      # Past what a document's schema takes, so the view's own bound is what refuses it.
      description = String.duplicate("A line an assistant reads. ", 10_000)

      large =
        update_in(kept.document["capabilities"], fn [capability] ->
          [Map.put(capability, "description", description)]
        end)

      {:ok, document} = Repo.transact(fn -> {:ok, Assistants.keep(c.application.id, large)} end)

      Repo.update_all(from(d in Deployment, where: d.application_id == ^c.application.id),
        set: [assistant_document_id: document]
      )

      {token, _sign_in} = assistant_token(c.grace, @read, c.staging)

      log =
        capture_log(fn -> assert view(token, c.staging.name) == {:error, :view_too_large} end)

      assert log =~ "refused the view of person #{c.grace.id} in #{c.staging.name}"
      assert log =~ "assistant documents of #{c.application.name}"
    end

    test "lists nothing for a person who holds nothing there", c do
      person = person_fixture()
      bind_role(person, "ehos.member")
      {token, _sign_in} = assistant_token(person, @both, c.staging)

      assert view(token, c.staging.name) ==
               {:ok, %{"environment" => c.staging.name, "applications" => []}}
    end

    test "is refused for an ended sign-in and mcp-inspector in production", c do
      {production, _sign_in} = assistant_token(c.grace, @both, c.production)
      assert view(production, c.production.name) == {:error, :invalid_target}

      {token, sign_in} = assistant_token(c.grace, @both, c.staging)
      :ok = SignInSessions.revoke_family(sign_in)
      assert view(token, c.staging.name) == {:error, :invalid_grant}
    end

    @tag evidence: "D-215"
    test "is refused once the environment is removed, and after one of its name is created again",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both, c.staging)
      remove!(c.staging)
      assert view(token, c.staging.name) == {:error, :invalid_grant}

      _again = environment_fixture(%{name: c.staging.name})
      assert view(token, c.staging.name) == {:error, :invalid_grant}
    end
  end

  defp exchange(token, resource),
    do: AssistantExchange.exchange(%{"subject_token" => token, "resource" => resource})

  defp view(token, environment) do
    with {:ok, json} <-
           AssistantExchange.view(%{"subject_token" => token, "environment" => environment}),
         do: {:ok, Jason.decode!(json)}
  end

  # An assistant token through a sign-in whose refresh family lives, as the token endpoint issues it:
  # made `ago:` seconds back, now by default.
  defp assistant_token(person, scopes, environment, client_id \\ @inspector, opts \\ []) do
    sign_in = Ecto.UUID.generate()

    Repo.insert!(%RefreshToken{
      token_hash: Ecto.UUID.generate(),
      family_id: sign_in,
      generation: 0,
      data: %{
        "client_id" => client_id,
        "subject" => person.id,
        "auth_time" => Clock.unix_now() - Keyword.get(opts, :ago, 0)
      },
      expires_at: Clock.unix_now() + 86_400,
      issued_at: DateTime.utc_now(:second)
    })

    address = Credentials.assistant_address(environment)

    {:ok, issued} =
      Credentials.issue_for_assistant(person, client_id, scopes, sign_in, {address, environment})

    {issued.token, sign_in}
  end

  # As removing an environment leaves its row (`Ehos.Environments`), for the name to be taken again.
  defp remove!(environment) do
    Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )
  end

  defp claims(token), do: token |> Joken.peek_claims() |> elem(1)

  # The decision the application's engine makes on the credential's `cap`.
  defp engine(credential, kind, capability) do
    claims = claims(credential)

    Authorizer.check(Actor.credential(claims["sub"], claims["cap"]), %Request{
      kind: kind,
      capability: capability,
      contract: __MODULE__,
      contract_id: "work",
      version: "1"
    })
  end

  defp rows(person) do
    Repo.all(
      from e in Event,
        where: e.action == "credential.assistant_exchange" and e.subject_id == ^person.id
    )
  end

  # Another application in force in staging, with a document that opens its query, where Grace
  # holds the role that grants it.
  defp bound_application!(c, opts \\ []) do
    name = "aide#{System.unique_integer([:positive])}"

    caps =
      for kind <- ~w(entries flag audited secret unbound)a,
          into: %{},
          do: {kind, "#{name}.#{kind}"}

    version = submit_manifest!(c.admin, manifest(name, caps))
    application = Repo.get!(Application, version.application_id)

    if Keyword.get(opts, :in_force, true),
      do: {:ok, _} = put_in_force(Scope.for_person(c.admin), version, c.staging)

    document =
      if Keyword.get(opts, :document, true), do: keep!(application, [{caps.entries, "query"}])

    deployment!(application, c.staging, version, c.admin, document)

    bind_role(c.grace, "#{name}.clerk", {:application, application.id, c.staging.id})
  end

  defp manifest(name, caps) do
    as_v5(%{
      "schema" => "ehos.manifest/v1",
      "application" => name,
      "capabilities" => [
        %{
          "name" => caps.entries,
          "query" => "entries",
          "label" => "Entries",
          "principals" => ["human"]
        },
        %{"name" => caps.flag, "command" => "flag", "label" => "Flag", "principals" => ["human"]},
        %{
          "name" => caps.audited,
          "record" => "audited",
          "label" => "Audited",
          "principals" => ["human"]
        },
        %{
          "name" => caps.secret,
          "query" => "secret",
          "label" => "Secret",
          "principals" => ["human"]
        },
        %{
          "name" => caps.unbound,
          "query" => "unbound",
          "label" => "Unbound",
          "principals" => ["human"]
        }
      ],
      "roles" => [
        %{
          "name" => "#{name}.clerk",
          "label" => "Clerk",
          "capabilities" => [caps.entries, caps.flag, caps.audited, caps.secret]
        }
      ]
    })
  end

  defp keep!(application, opened) do
    offered = AssistantFixtures.offering(Enum.map(opened, fn {name, kind} -> {name, kind} end))
    {:ok, kept} = Assistants.read(AssistantFixtures.bytes(opened), offered)
    {:ok, id} = Repo.transact(fn -> {:ok, Assistants.keep(application.id, kept)} end)
    id
  end

  defp deployment!(application, environment, version, admin, document) do
    digest = "sha256:" <> String.duplicate("a", 64)

    Repo.insert!(%Deployment{
      application_id: application.id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: "ghcr.io/empoweredhouse/#{application.name}@" <> digest,
      image_digest: digest,
      manifest_digest: version.digest,
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{application.name}-#{environment.name}",
      state: :active,
      deployed_by_id: admin.id,
      assistant_document_id: document
    })
  end
end
