defmodule EhosWeb.SignIn.BindingRaceTest do
  # D-66's Confirmation: a binding removed between the token endpoint's read and its issue. The
  # code exchange and the renewal decide under Ehos.Authority.lock_bindings(:shared), which a
  # binding's removal takes exclusively, so each waits for the removal and then sees it. Two
  # transactions have to see each other, so this runs outside the sandbox (Ehos.Unboxed), and
  # removes what it made.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import EhosWeb.SignInFlow, only: [code: 1, exchange: 2, refresh: 2, signed_in: 1]

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 2,
      remove_codes: 1,
      remove_application: 1,
      remove_environment: 1,
      remove_people: 1,
      remove_sign_ins: 2
    ]

  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{Client, ClientsMock, RefreshToken}

  @moduletag evidence: "D-66"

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
        remove_sign_ins(own, ids)
        remove_application(name)
        remove_environment(environment_name)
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

  test "a binding removed while a code exchange waits for it refuses the exchange, recorded, the code spent",
       c do
    code = Ehos.Unboxed.run(fn -> code(c) end)
    on_exit(fn -> remove_codes([code]) end)

    # The removal holds the bindings' lock until it commits.
    holder =
      Ehos.Unboxed.hold(fn -> {:ok, _removed} = RoleBindings.unbind(c.admin, c.binding.id) end)

    {exchange, backend} = Ehos.Unboxed.async(fn -> exchange(c, code) end)
    await_waiting_on_lock(exchange, backend)
    Ehos.Unboxed.commit(holder)

    conn = Task.await(exchange)
    assert %{"error" => "invalid_grant"} = refusal(conn)

    Ehos.Unboxed.run(fn ->
      assert [%Event{subject_id: subject}] = issuances(:refused, c.client.client_id)
      assert subject == c.grace.id

      refute Repo.exists?(
               from t in RefreshToken, where: t.data["client_id"] == ^c.client.client_id
             )

      # Spent, as a code is whatever its redemption answers: bound again, it is still refused.
      {:ok, _bound} = RoleBindings.bind(c.admin, c.grace.id, c.role, c.scope)
      assert %{"error" => "invalid_grant"} = c |> exchange(code) |> refusal()
    end)
  end

  test "a binding removed while a renewal waits for it refuses the renewal, recorded, the token kept",
       c do
    refresh_token = Ehos.Unboxed.run(fn -> signed_in(c)["refresh_token"] end)

    # The removal holds the bindings' lock until it commits.
    holder =
      Ehos.Unboxed.hold(fn -> {:ok, _removed} = RoleBindings.unbind(c.admin, c.binding.id) end)

    # The renewal's own connection, so the wait below is its own, not any other test's on a
    # database other worktrees share.
    {renewal, backend} = Ehos.Unboxed.async(fn -> refresh(c, refresh_token) end)
    await_waiting_on_lock(renewal, backend)
    Ehos.Unboxed.commit(holder)

    conn = Task.await(renewal)
    assert %{"error" => "invalid_grant"} = refusal(conn)

    Ehos.Unboxed.run(fn ->
      assert [%Event{subject_id: subject}] = issuances(:refused, c.client.client_id)
      assert subject == c.grace.id

      # Kept: bound again, the same token renews.
      {:ok, _bound} = RoleBindings.bind(c.admin, c.grace.id, c.role, c.scope)
      assert %{"access_token" => _} = c |> refresh(refresh_token) |> json_response(200)
    end)
  end

  ## Helpers

  # The refusal's body, or a failure that does not show the body: one that is not a refusal holds
  # the sign-in's tokens, and a failure's message can reach CI's log.
  defp refusal(conn) do
    assert conn.status == 400, "answered #{conn.status}, not refused"
    json_response(conn, 400)
  end

  defp issuances(outcome, client_id) do
    Repo.all(
      from e in Event,
        where:
          e.action == "credential.issue" and e.outcome == ^outcome and
            fragment("?->>'client_id'", e.details) == ^client_id
    )
  end
end
