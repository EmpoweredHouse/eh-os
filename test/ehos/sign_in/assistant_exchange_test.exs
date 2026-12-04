defmodule Ehos.SignIn.AssistantExchangeTest do
  # D-214: the `mcp` role's exchange of a person's assistant token for a credential to one
  # application, and the person's view of an environment.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.AssistantFixtures
  alias Ehos.Assistants
  alias Ehos.Audit.Event
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Repo
  alias Ehos.SignIn.AssistantExchange
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.RefreshToken
  alias EhosContract.Actor
  alias EhosContract.Authorizer
  alias EhosContract.Authorizer.Request

  @moduletag evidence: "D-214"

  @inspector "mcp-inspector"
  @read ["ehos.mcp.read"]
  @both ["ehos.mcp.read", "ehos.mcp.write"]
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  setup do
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

    grace = person_fixture()
    bind_role(grace, "#{name}.clerk", {:application, application.id, staging.id})
    bind_role(grace, "#{name}.clerk", {:application, application.id, production.id})

    %{
      admin: admin,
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
      {token, _sign_in} = assistant_token(c.grace, @both)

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
      {token, _sign_in} = assistant_token(c.grace, @read)

      assert {:ok, %{"access_token" => credential}} = exchange(token, c.address)
      assert claims(credential)["cap"] == [c.caps.entries]
    end

    test "a command, and a recording, under the read scope alone are refused by the engine", c do
      {token, _sign_in} = assistant_token(c.grace, @read)
      {:ok, %{"access_token" => credential}} = exchange(token, c.address)

      assert engine(credential, :query, c.caps.entries) == :ok
      assert engine(credential, :command, c.caps.flag) == {:error, :missing_capability}
      assert engine(credential, :record, c.caps.audited) == {:error, :missing_capability}
    end

    test "a capability the document hides is refused by the engine, though the person's role grants it",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both)
      {:ok, %{"access_token" => credential}} = exchange(token, c.address)

      assert engine(credential, :command, c.caps.flag) == :ok
      assert engine(credential, :query, c.caps.secret) == {:error, :missing_capability}
    end

    test "a credential exchanged a minute before its assistant token ends ends with it", c do
      {token, _sign_in} = assistant_token(c.grace, @both)
      expires_at = claims(token)["exp"]

      # The assistant token was issued nine minutes ago.
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(expires_at - 60) end)

      assert {:ok, %{"access_token" => credential, "expires_in" => 60}} =
               exchange(token, c.address)

      assert claims(credential)["exp"] == expires_at
    end

    test "a credential never outlives its assistant token, though the clock moves while it is signed",
         c do
      {token, _sign_in} = assistant_token(c.grace, @both)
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

      {token, _sign_in} = assistant_token(c.grace, @both)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "no_capability"}] = rows(c.grace)
    end

    test "mcp-inspector is refused in a production environment, another client is not", c do
      {inspector, _sign_in} = assistant_token(c.grace, @both)
      assert exchange(inspector, c.production_address) == {:error, :invalid_grant}

      assert [%Event{outcome: :refused, reason: "production"} = row] = rows(c.grace)
      assert row.environment_id == c.production.id

      {other, _sign_in} = assistant_token(c.grace, @both, "https://assistant.example/client")
      assert {:ok, _body} = exchange(other, c.production_address)
    end

    test "an ended sign-in is refused", c do
      {token, sign_in} = assistant_token(c.grace, @both)
      :ok = SignInSessions.revoke_family(sign_in)

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "sign_in_ended"}] = rows(c.grace)
    end

    test "a sign-in past its last refresh token is refused", c do
      {token, sign_in} = assistant_token(c.grace, @both)

      Repo.update_all(from(t in RefreshToken, where: t.family_id == ^sign_in),
        set: [expires_at: Clock.unix_now() - 1]
      )

      assert exchange(token, c.address) == {:error, :invalid_grant}
    end

    test "a person disabled is refused", c do
      {token, _sign_in} = assistant_token(c.grace, @both)
      Repo.update!(Ecto.Changeset.change(c.grace, disabled_at: DateTime.utc_now(:second)))

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert [%Event{outcome: :refused, reason: "disabled"}] = rows(c.grace)
    end

    test "an address that is no application's is refused", c do
      {token, _sign_in} = assistant_token(c.grace, @both)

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
      {token, _sign_in} = assistant_token(c.grace, @read)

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
      {token, sign_in} = assistant_token(c.grace, @both)
      :ok = SignInSessions.revoke_family(sign_in)

      Ehos.RateLimits.stub_hits(%{
        "credential.assistant_exchange_refused_in_decision:person:#{c.grace.id}:client:#{@inspector}" =>
          {:deny, 1_000}
      })

      assert exchange(token, c.address) == {:error, :invalid_grant}
      assert rows(c.grace) == []
    end
  end

  describe "the person's view" do
    test "lists each application of the environment with what the exchange would carry", c do
      {token, _sign_in} = assistant_token(c.grace, @read)

      assert {:ok, %{"environment" => environment, "applications" => [view]}} =
               view(token, c.staging.name)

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

    test "lists nothing for a person who holds nothing there", c do
      {token, _sign_in} = assistant_token(person_fixture(), @both)

      assert view(token, c.staging.name) ==
               {:ok, %{"environment" => c.staging.name, "applications" => []}}
    end

    test "is refused for an ended sign-in, an environment that is none, and mcp-inspector in production",
         c do
      {token, sign_in} = assistant_token(c.grace, @both)

      assert view(token, "nowhere") == {:error, :invalid_target}
      assert view(token, c.production.name) == {:error, :invalid_target}

      :ok = SignInSessions.revoke_family(sign_in)
      assert view(token, c.staging.name) == {:error, :invalid_grant}
    end
  end

  defp exchange(token, resource),
    do: AssistantExchange.exchange(%{"subject_token" => token, "resource" => resource})

  defp view(token, environment),
    do: AssistantExchange.view(%{"subject_token" => token, "environment" => environment})

  # An assistant token through a sign-in whose refresh family lives, as the token endpoint issues it.
  defp assistant_token(person, scopes, client_id \\ @inspector) do
    sign_in = Ecto.UUID.generate()

    Repo.insert!(%RefreshToken{
      token_hash: Ecto.UUID.generate(),
      family_id: sign_in,
      generation: 0,
      data: %{"client_id" => client_id, "subject" => person.id},
      expires_at: Clock.unix_now() + 86_400,
      issued_at: DateTime.utc_now(:second)
    })

    {:ok, issued} = Credentials.issue_for_assistant(person, client_id, scopes, sign_in)
    {issued.token, sign_in}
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
