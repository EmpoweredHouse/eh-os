defmodule Ehos.CredentialsTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Credentials.Keys

  @moduletag evidence: "D-33"

  @accountant "office.accountant"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    {:ok, _} = put_in_force(admin, version, staging)
    {:ok, _} = put_in_force(admin, version, production)

    # D-131: the console's Credentials page is for someone let in, as an invitation lets them in.
    grace = person_fixture()
    {:bound, _} = Ehos.Authority.bind_member(grace)
    bind_role(grace, @accountant, {:application, version.application_id, staging.id})

    %{
      administrator: administrator,
      admin: admin,
      version: version,
      app: version.application_id,
      staging: staging,
      production: production,
      grace: grace
    }
  end

  defp latest(action) do
    Repo.one(
      from e in Event, where: e.action == ^action, order_by: [desc: e.occurred_at], limit: 1
    )
  end

  defp claims(token) do
    {:ok, header} = Joken.peek_header(token)
    {:ok, claims} = Joken.peek_claims(token)
    {header, claims}
  end

  # A token signed by `key` with any claims, to present what EHOS would never issue.
  defp signed(claims, %{kid: kid, jwk: jwk}, alg \\ "Ed25519") do
    {_modules, map} = JOSE.JWK.to_map(jwk)
    signer = Joken.Signer.create(alg, map, %{"kid" => kid})
    {:ok, token, _claims} = Joken.encode_and_sign(claims, signer)
    token
  end

  defp valid_claims(overrides) do
    now = System.os_time(:second)

    Map.merge(
      %{
        "iss" => Credentials.issuer(),
        "sub" => Ecto.UUID.generate(),
        "aud" => "ehos",
        "iat" => now,
        "exp" => now + 600,
        "jti" => Ecto.UUID.generate(),
        "cap" => []
      },
      overrides
    )
  end

  describe "issuing for an application × environment" do
    test "carries the capabilities the roles bound there grant, sorted, for ten minutes", c do
      assert {:ok, issued} =
               Credentials.issue(Scope.for_person(c.grace), {:application, c.app, c.staging.id})

      {header, claims} = claims(issued.token)

      assert header["alg"] == "Ed25519"
      assert header["kid"] == Keys.get().current.kid
      assert claims["iss"] == Credentials.issuer()
      assert claims["sub"] == c.grace.id
      assert claims["aud"] == "office/#{c.staging.name}"
      assert claims["exp"] - claims["iat"] == 600
      assert is_binary(claims["jti"])
      # #2158: the application's record names the console as the client of each call made with it.
      assert claims["client_id"] == "console"

      granted = Applications.roles(c.version)[@accountant]
      assert claims["cap"] == Enum.sort(granted)
      assert issued.capabilities == claims["cap"]
      assert DateTime.to_unix(issued.expires_at) == claims["exp"]

      # #184: described from the same read of the version in force, and nothing more.
      assert Map.keys(issued.described) == issued.capabilities

      assert issued.described["office.retrigger_verification"].label ==
               "Ponowienie weryfikacji rejestrowej"
    end

    test "is recorded with the audience, the capabilities and the jti, but never the token", c do
      {:ok, issued} =
        Credentials.issue(Scope.for_person(c.grace), {:application, c.app, c.staging.id})

      event = latest("credential.issue")

      assert %Event{outcome: :allowed, actor_id: actor, subject_id: actor, via: :console} = event
      assert actor == c.grace.id
      assert {event.application_id, event.environment_id} == {c.app, c.staging.id}

      assert event.details["audience"] == issued.audience
      assert event.details["capabilities"] == issued.capabilities
      assert event.details["jti"] == issued.jti
      assert event.details["roles"] == [@accountant]
      refute inspect(event) =~ issued.token
    end

    @tag evidence: "FM-16"
    test "is refused and recorded where no role is bound to the caller", c do
      linus = person_fixture()
      {:bound, _} = Ehos.Authority.bind_member(linus)

      assert Credentials.issue(Scope.for_person(linus), {:application, c.app, c.staging.id}) ==
               {:error, :no_capability}

      event = latest("credential.issue")

      assert %Event{outcome: :refused, reason: "no_capability", actor_id: actor} = event
      assert actor == linus.id
      assert {event.application_id, event.environment_id} == {c.app, c.staging.id}
      assert event.details["roles"] == []
    end

    @tag evidence: "FM-16"
    test "is refused when the only role bound is one the version in force no longer has", c do
      viewer = %{
        "name" => "office.viewer",
        "label" => "Viewer",
        "capabilities" => ["office.open_month"]
      }

      without =
        update_in(manifest_fixture(), ["roles"], fn roles ->
          [viewer | Enum.reject(roles, &(&1["name"] == @accountant))]
        end)

      smaller = submit_manifest!(c.administrator, without)
      {:ok, _} = put_in_force(c.admin, smaller, c.staging)

      assert Credentials.issue(Scope.for_person(c.grace), {:application, c.app, c.staging.id}) ==
               {:error, :no_capability}

      assert %Event{reason: "no_capability", details: %{"roles" => [@accountant]}} =
               latest("credential.issue")
    end

    @tag evidence: "P-6"
    test "is refused in an environment where the caller's role is not bound", c do
      assert Credentials.issue(
               Scope.for_person(c.grace),
               {:application, c.app, c.production.id}
             ) == {:error, :no_capability}
    end

    test "never carries a platform capability: an administrator of the platform is refused", c do
      assert Credentials.issue(c.admin, {:application, c.app, c.staging.id}) ==
               {:error, :no_capability}
    end

    test "is refused for an audience that names nothing, and recorded with what was asked", c do
      scope = Scope.for_person(c.grace)

      for audience <- [
            {:application, "not-a-uuid", c.staging.id},
            {:application, c.app, Ecto.UUID.generate()},
            {:application, Ecto.UUID.generate(), c.staging.id},
            "office/staging"
          ] do
        assert Credentials.issue(scope, audience) == {:error, :unknown_audience}
        assert %Event{outcome: :refused, reason: "unknown_audience"} = latest("credential.issue")
      end
    end

    test "is refused to nobody and to a disabled person", c do
      assert Credentials.issue(nil, {:application, c.app, c.staging.id}) == {:error, :forbidden}

      disabled = %{c.grace | disabled_at: DateTime.utc_now(:second)}

      assert Credentials.issue(Scope.for_person(disabled), {:application, c.app, c.staging.id}) ==
               {:error, :forbidden}
    end
  end

  describe "issuing for EHOS's API" do
    test "proves who is calling and carries no capability", c do
      assert {:ok, issued} = ehos_credential(c.grace)
      {_header, claims} = claims(issued.token)

      assert claims["aud"] == "ehos"
      assert claims["sub"] == c.grace.id
      assert claims["cap"] == []
      assert claims["client_id"] == "console"

      event = latest("credential.issue")
      assert %Event{outcome: :allowed, application_id: nil, details: details} = event
      assert details["audience"] == "ehos"
    end
  end

  describe "what the console offers" do
    test "EHOS's API, and every application × environment where an application role is bound",
         c do
      assert Credentials.audiences(Scope.for_person(c.grace)) == [
               {"EHOS's API", :ehos},
               {"office in #{c.staging.name}", {:application, c.app, c.staging.id}}
             ]

      assert Credentials.audiences(c.admin) == [{"EHOS's API", :ehos}]
      assert Credentials.audiences(nil) == []
    end
  end

  describe "verifying a credential presented to EHOS" do
    test "accepts one it issued for that audience", c do
      {:ok, issued} = ehos_credential(c.grace)

      assert {:ok, %{"sub" => sub}} = Credentials.verify(issued.token, "ehos")
      assert sub == c.grace.id
    end

    test "refuses one for another audience", c do
      {:ok, issued} =
        Credentials.issue(Scope.for_person(c.grace), {:application, c.app, c.staging.id})

      assert Credentials.verify(issued.token, "ehos") == {:error, :wrong_audience}
    end

    test "refuses one that has expired" do
      now = System.os_time(:second)
      token = signed(valid_claims(%{"iat" => now - 700, "exp" => now - 100}), Keys.get().current)

      assert Credentials.verify(token, "ehos") == {:error, :expired}
    end

    test "refuses one signed by a key that is not in the set, even under a known kid" do
      foreign = Keys.generate().current

      assert Credentials.verify(signed(valid_claims(%{}), foreign), "ehos") ==
               {:error, :unknown_key}

      impostor = %{foreign | kid: Keys.get().current.kid}

      assert Credentials.verify(signed(valid_claims(%{}), impostor), "ehos") ==
               {:error, :bad_signature}
    end

    test "refuses another issuer, another algorithm, and what is not a credential" do
      current = Keys.get().current

      assert Credentials.verify(
               signed(valid_claims(%{"iss" => "https://elsewhere"}), current),
               "ehos"
             ) ==
               {:error, :wrong_issuer}

      hs256 = Joken.Signer.create("HS256", "a shared secret", %{"kid" => current.kid})
      {:ok, token, _claims} = Joken.encode_and_sign(valid_claims(%{}), hs256)
      assert Credentials.verify(token, "ehos") == {:error, :malformed}

      assert Credentials.verify("not a token", "ehos") == {:error, :malformed}

      assert Credentials.verify(signed(Map.delete(valid_claims(%{}), "sub"), current), "ehos") ==
               {:error, :malformed}
    end

    test "during a rotation accepts a credential signed with the previous key until it expires" do
      old = Keys.generate()
      new = Keys.generate()
      rotated = %Keys{current: new.current, all: [new.current, old.current]}

      token = signed(valid_claims(%{}), old.current)
      assert {:ok, _claims} = Credentials.verify(token, "ehos", rotated)

      # Once the previous key is removed, what it signed is refused.
      assert Credentials.verify(token, "ehos", new) == {:error, :unknown_key}
    end
  end
end
