defmodule Ehos.SignIn.ClientsTest do
  # D-64, D-68, D-69: a release's clients of sign-in are its deployments that sign people in. The
  # poller keeps the key the operator reports in the deployment's row, and a client exists while
  # the application's active deployment there has signIn and a key, and no longer.
  use Ehos.DataCase, async: true, group: :ledger_application
  use Hammox.Protect, module: Ehos.SignIn.ClientsImpl, behaviour: Ehos.SignIn.Clients

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Authority.Principal
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Domains.Mapping
  alias Ehos.Environments.Environment
  alias Ehos.Operator.Workload
  alias Ehos.SignIn
  alias Ehos.SignIn.{Agreements, Client, ClientsMock, Token}

  @moduletag evidence: "D-64"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{admin: Scope.for_person(administrator), target: target}
  end

  # The ledger's manifest in ehos.yaml/v2, signing people in unless told otherwise.
  defp manifest(sign_in \\ %{}) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.put("ehos_yaml", "ehos.yaml/v2")
    |> then(&if(sign_in, do: Map.put(&1, "sign_in", sign_in), else: &1))
    |> Jason.encode!()
  end

  defp deploy(c, manifest, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, manifest)
    deployment
  end

  # A key as the operator makes it: its private JWK, and the public half it reports.
  defp key do
    {:ok, workload} =
      Workload.from_deployment(%{
        "spec" => %{
          "application" => "ledger",
          "environment" => "production",
          "image" => @image,
          "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
          "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"},
          "signIn" => %{"applications" => []}
        }
      })

    json = Workload.sign_in_key(workload)["stringData"]["client.jwk"]
    {:ok, public} = Workload.public_key(json)
    {Jason.decode!(json), public}
  end

  # The deployment's object, as the operator reports it: available, running its digest, with a key.
  defp reported(%Deployment{} = deployment, public) do
    status =
      %{
        "deployment" => deployment.id,
        "image" => deployment.image_digest,
        "conditions" => [
          %{"type" => "Available", "status" => "True", "reason" => "Available"},
          %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
        ]
      }
      |> then(&if(public, do: Map.put(&1, "clientKey", public), else: &1))

    %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => status
      }
    }
  end

  defp reconcile(objects), do: Deployments.reconcile(objects, pending_after: 30_000)

  defp client_id(c), do: "ledger/#{c.target.name}"

  describe "a deployment that signs people in" do
    test "is a client once active with the key the operator reported, as D-68 derives it", c do
      {_private, public} = key()
      deployment = deploy(c, manifest(%{"applications" => ["pages"]}))
      assert deployment.spec["signIn"] == %{"applications" => ["pages"]}

      reconcile(reported(deployment, public))
      assert Repo.reload!(deployment).client_key == public

      domain = URI.parse(Credentials.issuer()).host
      address = "https://ledger.#{c.target.name}.#{domain}"

      assert fetch(client_id(c)) ==
               {:ok,
                %Client{
                  client_id: client_id(c),
                  redirect_uri: address <> "/auth/ehos/callback",
                  post_logout_redirect_uri: address <> "/",
                  jwks: %{"keys" => [public]},
                  own: client_id(c),
                  # pages is named, and not agreed (D-70).
                  resources: %{address => client_id(c)}
                }}
    end

    @tag evidence: "D-155"
    test "returns to both hosts while a mapping switches it, then to the domain alone", c do
      {_private, public} = key()
      deployment = deploy(c, manifest())
      reconcile(reported(deployment, public))
      address = "https://ledger.#{c.target.name}.#{URI.parse(Credentials.issuer()).host}"

      mapping =
        Repo.insert!(%Mapping{
          name: "ledger.client.example",
          application_id: deployment.application_id,
          environment_id: deployment.environment_id,
          entry: "web",
          state: :switching,
          switched: true,
          mapped_by_id: Repo.one(from p in Principal, limit: 1, select: p.id),
          next_check_at: DateTime.utc_now()
        })

      assert {:ok, switching} = fetch(client_id(c))

      assert Client.redirect_uris(switching) == [
               address <> "/auth/ehos/callback",
               "https://ledger.client.example/auth/ehos/callback"
             ]

      assert Client.post_logout_redirect_uris(switching) ==
               [address <> "/", "https://ledger.client.example/"]

      _active = mapping |> Ecto.Changeset.change(state: :active) |> Repo.update!()
      assert {:ok, active} = fetch(client_id(c))

      assert {Client.redirect_uris(active), Client.post_logout_redirect_uris(active)} ==
               {["https://ledger.client.example/auth/ehos/callback"],
                ["https://ledger.client.example/"]}

      assert active.resources == %{address => client_id(c)}
    end

    test "is no client before it is active, or before its key is known", c do
      {_private, public} = key()
      deployment = deploy(c, manifest())

      assert fetch(client_id(c)) == :error

      # Active, with no key reported: the operator has not made it yet.
      reconcile(reported(deployment, nil))
      assert Repo.reload!(deployment).state == :active
      assert fetch(client_id(c)) == :error

      reconcile(reported(deployment, public))
      assert {:ok, %Client{}} = fetch(client_id(c))
    end

    test "stops being a client once a later deployment does not sign people in", c do
      {_private, public} = key()
      first = deploy(c, manifest())
      reconcile(reported(first, public))
      assert {:ok, %Client{}} = fetch(client_id(c))

      later = deploy(c, manifest(nil), @later)
      reconcile(reported(later, nil))
      assert Repo.reload!(first).state == :superseded
      assert fetch(client_id(c)) == :error
    end

    test "stops being a client once its key is no longer reported", c do
      {_private, public} = key()
      deployment = deploy(c, manifest())
      reconcile(reported(deployment, public))

      reconcile(reported(deployment, nil))
      assert Repo.reload!(deployment).client_key == nil
      assert fetch(client_id(c)) == :error
    end

    test "stops being a client once its environment is removed", c do
      {_private, public} = key()
      deployment = deploy(c, manifest())
      reconcile(reported(deployment, public))

      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now()]
      )

      assert fetch(client_id(c)) == :error
    end

    # The key is the workload's: a stalled rollout's status names the stalled deployment while
    # the one before it keeps serving, and a key made again then is still the one it is trusted with.
    test "takes the key the operator reports while a later rollout is stalled and put back", c do
      {_private, public} = key()
      first = deploy(c, manifest())
      reconcile(reported(first, public))

      stalled = deploy(c, manifest(), @later)

      stall =
        update_in(reported(stalled, public), [stalled.object, "status"], fn status ->
          status
          |> Map.put("conditions", [
            %{
              "type" => "Progressing",
              "status" => "False",
              "reason" => "ProgressDeadlineExceeded"
            }
          ])
          |> Map.put("stalled", 1)
        end)

      reconcile(stall)
      assert Repo.reload!(stalled).state == :failed
      assert Repo.reload!(first).state == :active

      # The Secret deleted and made again: another key, reported on the stalled one's status.
      {_private, again} = key()
      reconcile(put_in(stall, [stalled.object, "status", "clientKey"], again))

      assert {:ok, %Client{jwks: %{"keys" => [^again]}}} = fetch(client_id(c))

      # And once the operator reports none, it is no client.
      reconcile(update_in(stall, [stalled.object, "status"], &Map.delete(&1, "clientKey")))
      assert fetch(client_id(c)) == :error
    end

    test "keeps only D-68's public key of what a status reports", c do
      {private, public} = key()
      deployment = deploy(c, manifest())

      # A status written before the CRD held it: a private member is never kept, and no other kind.
      reconcile(reported(deployment, Map.put(public, "d", private["d"])))
      assert Repo.reload!(deployment).client_key == public

      for other <- [
            Map.put(public, "kty", "oct"),
            Map.put(public, "crv", "Ed448"),
            Map.put(public, "alg", "EdDSA"),
            Map.put(public, "use", "enc"),
            Map.put(public, "x", "short"),
            Map.put(public, "kid", String.duplicate("!", 43)),
            Map.delete(public, "x")
          ] do
        reconcile(reported(deployment, other))
        assert Repo.reload!(deployment).client_key == nil, inspect(other)
      end
    end
  end

  describe "the applications its pages call (D-64, D-68, D-70)" do
    setup c do
      {:ok, _tax} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2("tax") |> Jason.encode!()
        )

      tax = Ehos.Applications.get_application_by_name("tax")
      tax_side = person_fixture()

      bind_role(
        tax_side,
        "ehos.application_administrator",
        {:application, tax.id, c.target.id}
      )

      domain = URI.parse(Credentials.issuer()).host

      %{
        tax: tax,
        tax_side: Scope.for_person(tax_side),
        tax_address: "https://tax.#{c.target.name}.#{domain}",
        own_address: "https://ledger.#{c.target.name}.#{domain}"
      }
    end

    defp resources(c) do
      {:ok, %Client{resources: resources}} = fetch(client_id(c))
      resources
    end

    test "are its resources only once their side agrees, each at its one address", c do
      {_private, public} = key()
      deployment = deploy(c, manifest(%{"applications" => ["tax"]}))
      reconcile(reported(deployment, public))

      # Declared is asking: only its own application.
      assert resources(c) == %{c.own_address => client_id(c)}

      {:ok, _} = Agreements.agree(c.tax_side, "ledger", c.tax, c.target)

      assert resources(c) == %{
               c.own_address => client_id(c),
               c.tax_address => "tax/#{c.target.name}"
             }

      # Withdrawn: gone from the next request.
      {:ok, _} = Agreements.withdraw(c.tax_side, "ledger", c.tax, c.target)
      assert resources(c) == %{c.own_address => client_id(c)}
    end

    test "an agreed application its active deployment no longer names is none of them", c do
      {_private, public} = key()
      first = deploy(c, manifest(%{"applications" => ["tax"]}))
      reconcile(reported(first, public))
      {:ok, _} = Agreements.agree(c.tax_side, "ledger", c.tax, c.target)

      later = deploy(c, manifest(%{}), @later)
      reconcile(reported(later, public))
      assert resources(c) == %{c.own_address => client_id(c)}

      # Named again, the agreement still holds (D-70): it was given to ledger's pages.
      again = deploy(c, manifest(%{"applications" => ["tax"]}))
      reconcile(reported(again, public))
      assert Map.has_key?(resources(c), c.tax_address)
    end

    # D-68's Confirmation: another of its addresses is refused, as invalid_target.
    test "an agreed application's other address is invalid_target at the authorization endpoint",
         c do
      {_private, public} = key()
      deployment = deploy(c, manifest(%{"applications" => ["tax"]}))
      reconcile(reported(deployment, public))
      {:ok, _} = Agreements.agree(c.tax_side, "ledger", c.tax, c.target)
      mock_fetch_from_deployments()
      {:ok, client} = fetch(client_id(c))

      request = fn resource ->
        SignIn.authorize(
          %{
            "response_type" => "code",
            "client_id" => client.client_id,
            "redirect_uri" => client.redirect_uri,
            "scope" => "openid",
            "state" => "s",
            "nonce" => "n",
            "code_challenge" => String.duplicate("c", 43),
            "code_challenge_method" => "S256",
            "resource" => resource
          },
          nil,
          nil
        )
      end

      # Its one address goes on to sign the person in.
      assert request.(c.tax_address) == {:sign_in, :required}

      for other <- [
            c.tax_address <> "/",
            String.replace(c.tax_address, "https://tax.", "https://tax-api."),
            String.replace(c.tax_address, "https://", "http://")
          ] do
        assert {:redirect, url} = request.(other)
        assert URI.decode_query(URI.parse(url).query)["error"] == "invalid_target", other
      end
    end
  end

  # An object whose name another application's in another environment collides with
  # (<application>-<environment>) is never trusted for this one's client.
  test "takes no key from a status about another application's deployment", c do
    {_private, public} = key()
    deployment = deploy(c, manifest())

    for about <- [Ecto.UUID.generate(), "not an id"] do
      reconcile(
        put_in(reported(deployment, public), [deployment.object, "status", "deployment"], about)
      )

      assert Repo.reload!(deployment).client_key == nil
    end
  end

  test "a deployment that does not sign people in is no client, whatever its status says", c do
    {_private, public} = key()
    deployment = deploy(c, manifest(nil))
    reconcile(reported(deployment, public))

    assert fetch(client_id(c)) == :error
  end

  # D-81: its key identifies it to EHOS once step 7's grant takes it, never as a client of sign-in.
  @tag evidence: "D-81"
  @tag evidence: "D-81"
  test "a deployment that only reads the people is a client of client_credentials alone, once its key is reported",
       c do
    {_private, public} = key()

    people =
      manifest(nil)
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> put_in(["needs", "people"], "read")
      |> Jason.encode!()

    deployment = deploy(c, people)
    assert fetch(client_id(c)) == :error

    reconcile(reported(deployment, public))
    assert Repo.reload!(deployment).client_key

    assert {:ok, %Client{} = client} = fetch(client_id(c))
    assert client.grant_types == ["client_credentials"]
    assert client.workload == {deployment.application_id, deployment.environment_id}

    assert {client.redirect_uri, client.post_logout_redirect_uri, client.resources} ==
             {nil, nil, %{}}

    refute Client.signs_in?(client)
    assert Client.calls_as_itself?(client)
  end

  @tag evidence: "D-81"
  test "a deployment that signs people in and reads them is one client with all three grants",
       c do
    {_private, public} = key()

    both =
      manifest()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> put_in(["needs", "people"], "read")
      |> Jason.encode!()

    deployment = deploy(c, both)
    reconcile(reported(deployment, public))

    assert {:ok, %Client{} = client} = fetch(client_id(c))
    assert client.grant_types == ["authorization_code", "refresh_token", "client_credentials"]
    assert client.workload == {deployment.application_id, deployment.environment_id}
    assert client.redirect_uri =~ "/auth/ehos/callback"
    assert Client.signs_in?(client) and Client.calls_as_itself?(client)
  end

  # D-140: a workload that only sends mail calls EHOS's API as itself, as one that reads the people.
  @tag evidence: "D-140"
  test "a deployment that only sends mail is a client of client_credentials alone, once its key is reported",
       c do
    {_private, public} = key()

    mail =
      manifest(nil)
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> put_in(["needs", "mail"], %{"level" => "internal"})
      |> Jason.encode!()

    deployment = deploy(c, mail)
    assert fetch(client_id(c)) == :error

    reconcile(reported(deployment, public))

    assert {:ok, %Client{} = client} = fetch(client_id(c))
    assert client.grant_types == ["client_credentials"]
    assert client.workload == {deployment.application_id, deployment.environment_id}
    refute Client.signs_in?(client)
    assert Client.calls_as_itself?(client)
  end

  test "a client_id that names no application in an environment is none" do
    for id <- ["ledger", "ledger/production/x", "", "/", "nobody/production"] do
      assert fetch(id) == :error, inspect(id)
    end
  end

  # D-68's Confirmation: the key file the operator writes signs an assertion the token endpoint
  # accepts, by its kid, and an assertion under another kid is refused.
  test "the operator's key file signs an assertion the token endpoint accepts", c do
    {private, public} = key()
    deployment = deploy(c, manifest())
    reconcile(reported(deployment, public))
    mock_fetch_from_deployments()

    jwk = JOSE.JWK.from_map(private)

    assertion = fn kid ->
      claims = %{
        "iss" => client_id(c),
        "sub" => client_id(c),
        "aud" => Credentials.issuer() <> Token.path(),
        "jti" => Ecto.UUID.generate(),
        "iat" => System.os_time(:second),
        "exp" => System.os_time(:second) + 60
      }

      {_modules, token} =
        jwk
        |> JOSE.JWT.sign(%{"alg" => "Ed25519", "kid" => kid}, claims)
        |> JOSE.JWS.compact()

      %{
        "grant_type" => "refresh_token",
        "refresh_token" => "none",
        "client_assertion_type" => "urn:ietf:params:oauth:client-assertion-type:jwt-bearer",
        "client_assertion" => token
      }
    end

    # Authenticated: refused for the refresh token it names, not for the client.
    assert {:error, 400, "invalid_grant", _} = Token.token(assertion.(private["kid"]))
    assert {:error, 401, "invalid_client", _} = Token.token(assertion.("another"))
  end

  # The clients of sign-in are those the deployments make, as in a release.
  defp mock_fetch_from_deployments,
    do: stub(ClientsMock, :fetch, &fetch/1)
end
