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
      committed_person: 2,
      remove_application: 1,
      remove_codes: 1,
      remove_environment: 1,
      remove_on_exit: 1,
      remove_sign_ins: 2
    ]

  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{Client, ClientsMock}
  alias Ehos.SignInSessions.RefreshToken

  @moduletag evidence: "D-66"

  setup {Ehos.Unboxed, :global_bindings_lock}
  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "raced#{suffix}"
    environment_name = "raced-#{suffix}"
    own = "#{name}/#{environment_name}"

    # By names chosen here and the people as they are made: an administrator left committed
    # would be every later test's.
    people =
      remove_on_exit(fn people ->
        remove_sign_ins(own, people)
        remove_application(name)
        remove_environment(environment_name)
      end)

    {admin, grace, environment, binding, scope} =
      Ehos.Unboxed.run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        admin = Scope.for_person(administrator)
        environment = environment_fixture(%{name: environment_name})

        version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

        {:ok, _} = put_in_force(admin, version, environment)

        grace = committed_person(people, person_fixture())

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

    mock_fetch(%{own => client})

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

    assert refusal(conn) == %{
             "error" => "invalid_grant",
             "error_description" => "no role in any application of the sign-in"
           }

    Ehos.Unboxed.run(fn ->
      assert [%Event{subject_id: subject}] = issuances(:refused, c.client.client_id)
      assert subject == c.grace.id

      refute Repo.exists?(
               from t in RefreshToken, where: t.data["client_id"] == ^c.client.client_id
             )

      # Spent, as a code is whatever its redemption answers: bound again, it is still refused.
      {:ok, _bound} = RoleBindings.bind(c.admin, c.grace.id, c.role, c.scope)

      assert c |> exchange(code) |> refusal() == %{
               "error" => "invalid_grant",
               "error_description" => "invalid grant"
             }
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

    assert refusal(conn) == %{
             "error" => "invalid_grant",
             "error_description" => "no role in the client's application"
           }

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

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))
end
