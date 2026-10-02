defmodule EhosWeb.SignIn.RenewalRaceTest do
  # D-66's Confirmation: a binding removed between the token endpoint's read and its issue. The
  # renewal decides under Ehos.Authority.lock_bindings(:shared), which a binding's removal takes
  # exclusively, so the renewal waits for the removal and then sees it. Two transactions have to
  # see each other, so this runs outside the sandbox (Ehos.Unboxed), and removes what it made.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.Unboxed, only: [remove_people: 1]
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{Client, ClientsMock}

  @moduletag evidence: "D-66"

  @verifier String.duplicate("v", 43)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "raced#{suffix}"
    environment_name = "raced-#{suffix}"
    own = "#{name}/#{environment_name}"

    # Registered before anything is committed, by names chosen here and the people as they are
    # made, so that a setup failing half way leaves nothing behind: an administrator left
    # committed would be every later test's. The people go last, as the rest names them.
    {:ok, people} = Agent.start(fn -> [] end)

    on_exit(fn ->
      ids = Agent.get(people, & &1)

      # The people, the administrator among them, go even if removing the rest fails.
      try do
        remove(name, environment_name, own, ids)
      after
        remove_people(ids)
      end

      Agent.stop(people)
    end)

    {admin, grace, environment, binding, scope} =
      Ehos.Unboxed.run(fn ->
        administrator = person_fixture()
        Agent.update(people, &[administrator.id | &1])
        bind_role(administrator, "ehos.administrator")
        admin = Scope.for_person(administrator)
        environment = environment_fixture(%{name: environment_name})

        version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

        {:ok, _} = Applications.activate(admin, version, environment)

        grace = person_fixture()
        Agent.update(people, &[grace.id | &1])

        scope = {:application, version.application_id, environment.id}
        {:ok, binding} = RoleBindings.bind(admin, grace.id, "#{name}.accountant", scope)
        {admin, grace, environment, binding, scope}
      end)

    address = "https://#{name}.#{environment.name}.ehos.test"
    key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    client = %Client{
      client_id: own,
      redirect_uri: address <> "/auth/ehos/callback",
      post_logout_redirect_uri: address <> "/",
      jwks: %{"keys" => [Map.put(public, "alg", "Ed25519")]},
      own: own,
      resources: %{address => own}
    }

    stub(ClientsMock, :fetch, fn
      ^own -> {:ok, client}
      _other -> :error
    end)

    %{
      admin: admin,
      grace: grace,
      binding: binding,
      role: "#{name}.accountant",
      scope: scope,
      client: client,
      key: key
    }
  end

  test "a binding removed while a renewal waits for it refuses the renewal, recorded, the token kept",
       c do
    refresh_token = Ehos.Unboxed.run(fn -> signed_in(c)["refresh_token"] end)

    # The removal holds the bindings' lock until it commits.
    holder =
      Ehos.Unboxed.hold(fn -> {:ok, _removed} = RoleBindings.unbind(c.admin, c.binding.id) end)

    test = self()

    # The renewal says which connection it decides on, so the wait below is its own, not any other
    # test's on a database other worktrees share.
    renewal =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
          send(test, {:backend, backend})
          refresh(c, refresh_token)
        end)
      end)

    assert_receive {:backend, backend}, 5_000
    await_waiting_on_lock(renewal, backend)
    Ehos.Unboxed.commit(holder)

    conn = Task.await(renewal)
    assert %{"error" => "invalid_grant"} = json_response(conn, 400)

    Ehos.Unboxed.run(fn ->
      assert [%Event{subject_id: subject}] = issuances(:refused, c.client.client_id)
      assert subject == c.grace.id

      # Kept: bound again, the same token renews.
      {:ok, _bound} = RoleBindings.bind(c.admin, c.grace.id, c.role, c.scope)
      assert %{"access_token" => _} = c |> refresh(refresh_token) |> json_response(200)
    end)
  end

  ## Helpers

  defp assertion(c) do
    now = System.os_time(:second)

    claims = %{
      "iss" => c.client.client_id,
      "sub" => c.client.client_id,
      "aud" => Credentials.issuer() <> "/oauth/token",
      "jti" => Ecto.UUID.generate(),
      "iat" => now,
      "exp" => now + 60
    }

    {_modules, map} = JOSE.JWK.to_map(c.key)
    {:ok, token, _claims} = Joken.encode_and_sign(claims, Joken.Signer.create("Ed25519", map))
    token
  end

  defp token(c, params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(
      "/oauth/token",
      URI.encode_query(
        Map.merge(params, %{
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion(c)
        })
      )
    )
  end

  defp signed_in(c) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    query =
      URI.encode_query(%{
        "response_type" => "code",
        "client_id" => c.client.client_id,
        "redirect_uri" => c.client.redirect_uri,
        "scope" => "openid",
        "state" => "the-state",
        "nonce" => "the-nonce",
        "code_challenge" => challenge,
        "code_challenge_method" => "S256"
      })

    %{"code" => code} =
      build_conn()
      |> log_in_person(c.grace)
      |> get("/oauth/authorize?" <> query)
      |> redirected_to(302)
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()

    c
    |> token(%{
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => c.client.redirect_uri,
      "code_verifier" => @verifier
    })
    |> json_response(200)
  end

  defp refresh(c, refresh_token),
    do: token(c, %{"grant_type" => "refresh_token", "refresh_token" => refresh_token})

  defp issuances(outcome, client_id) do
    Repo.all(
      from e in Event,
        where:
          e.action == "credential.issue" and e.outcome == ^outcome and
            fragment("?->>'client_id'", e.details) == ^client_id
    )
  end

  # What the setup and the test committed, sign-in's rows among them (see Ehos.Unboxed). The
  # audit record refuses deletion, which a superuser may lift for one transaction, as
  # Ehos.Unboxed.remove_people/1 does. The rest is deleted in one transaction with every constraint
  # in force, so a row this list misses that names the application, the environment or a person
  # fails the cleanup, rolled back, rather than being left behind.
  defp remove(name, environment_name, client_id, people) do
    Ehos.Unboxed.run(fn ->
      {:ok, :removed} = Repo.transact(fn -> audit_removed(name, environment_name, client_id) end)

      {:ok, :removed} =
        Repo.transact(fn -> rows_removed(name, environment_name, client_id, people) end)
    end)
  end

  defp rows_removed(name, environment_name, client_id, people) do
    for {statement, params} <- [
          {"DELETE FROM sign_in_refresh_tokens WHERE data->>'client_id' = $1", [client_id]},
          # A spent code keeps no data, only whom it was for.
          {"DELETE FROM sign_in_codes WHERE consumed_meta->>'subject' = ANY($1) " <>
             "OR data->>'client_id' = $2", [people, client_id]},
          {"DELETE FROM sign_in_client_assertions WHERE client_id = $1", [client_id]},
          {"DELETE FROM role_bindings WHERE application_id IN " <>
             "(SELECT id FROM applications WHERE name = $1)", [name]},
          {"DELETE FROM versions_in_force WHERE application_id IN " <>
             "(SELECT id FROM applications WHERE name = $1)", [name]},
          {"DELETE FROM manifest_versions WHERE application_id IN " <>
             "(SELECT id FROM applications WHERE name = $1)", [name]},
          {"DELETE FROM applications WHERE name = $1", [name]},
          {"DELETE FROM environments WHERE name = $1", [environment_name]}
        ],
        do: Repo.query!(statement, params)

    {:ok, :removed}
  end

  defp audit_removed(name, environment_name, client_id) do
    _ = Repo.query!("SET LOCAL session_replication_role = replica")

    _ =
      Repo.query!(
        "DELETE FROM audit_events WHERE application_id IN " <>
          "(SELECT id FROM applications WHERE name = $1) " <>
          "OR environment_id IN (SELECT id FROM environments WHERE name = $2) " <>
          "OR details->>'client_id' = $3",
        [name, environment_name, client_id]
      )

    {:ok, :removed}
  end

  # Until the renewal's connection is shown waiting on an advisory lock: the bindings' lock is the
  # one it takes before it reads them (Ehos.SignIn.Token). Fails if the renewal finishes first.
  defp await_waiting_on_lock(renewal, backend, attempts \\ 50)

  defp await_waiting_on_lock(_renewal, _backend, 0),
    do: flunk("the renewal never waited for the bindings' lock")

  defp await_waiting_on_lock(renewal, backend, attempts) do
    if result = Task.yield(renewal, 0), do: flunk("the renewal did not wait: #{inspect(result)}")

    %{rows: [[waiting]]} =
      Ehos.Unboxed.run(fn ->
        Repo.query!(
          "SELECT count(*) FROM pg_locks WHERE pid = $1 AND locktype = 'advisory' AND NOT granted",
          [backend]
        )
      end)

    if waiting == 0 do
      Process.sleep(100)
      await_waiting_on_lock(renewal, backend, attempts - 1)
    end
  end
end
