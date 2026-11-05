defmodule EhosWeb.SignIn.TokenLimitsTest do
  # D-113: the token endpoint under the installation's limits, a month absolute and a day idle,
  # instead of D-66's. Not async: the limits are the application's environment, which every
  # sign-in test reads.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import EhosWeb.SignInFlow
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock, RefreshToken}

  @moduletag evidence: "D-113"

  @month 30 * 86_400
  @day 86_400

  setup do
    previous = Elixir.Application.get_env(:ehos, Client)
    Elixir.Application.put_env(:ehos, Client, workload_limits: %{absolute: @month, idle: @day})

    on_exit(fn ->
      if previous,
        do: Elixir.Application.put_env(:ehos, Client, previous),
        else: Elixir.Application.delete_env(:ehos, Client)
    end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    version = submit_manifest!(administrator)
    {:ok, _} = put_in_force(admin, version, production)
    name = Repo.get!(Application, version.application_id).name
    own = "#{name}/#{production.name}"
    own_address = "https://#{name}.#{production.name}.ehos.test"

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

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, version.application_id, production.id}
    )

    %{client: client, key: key, grace: grace, own: own, own_address: own_address}
  end

  defp row(refresh_token), do: Repo.get(RefreshToken, Secret.hash(refresh_token))

  defp signed_in_ago(context, seconds) do
    body = signed_in(context)
    %RefreshToken{data: data} = row(body["refresh_token"])

    Repo.update_all(
      from(t in RefreshToken, where: t.token_hash == ^Secret.hash(body["refresh_token"])),
      set: [data: %{data | "auth_time" => System.os_time(:second) - seconds}]
    )

    body
  end

  test "a refresh token lives the installation's idle limit unused", context do
    # A minute ahead, so a read of the system clock would not match.
    now = DateTime.add(DateTime.utc_now(), 60)
    mock_now(now)
    body = signed_in(context)
    assert row(body["refresh_token"]).expires_at == DateTime.to_unix(now) + @day
  end

  test "a sign-in past D-66's twelve hours still renews within the installation's limit",
       context do
    body = signed_in_ago(context, 13 * 3600)

    assert %{"refresh_token" => _renewed} =
             context |> refresh(body["refresh_token"]) |> json_response(200)
  end

  test "a sign-in past the installation's absolute limit renews no more", context do
    body = signed_in_ago(context, @month)

    assert %{"error" => "invalid_grant"} =
             context |> refresh(body["refresh_token"]) |> json_response(400)
  end

  test "a person disabled is refused the next renewal however long the limits", context do
    body = signed_in(context)

    Repo.update_all(from(p in Accounts.Person, where: p.id == ^context.grace.id),
      set: [disabled_at: DateTime.utc_now()]
    )

    assert %{"error" => "invalid_grant"} =
             context |> refresh(body["refresh_token"]) |> json_response(400)
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))

  defp mock_now(now), do: stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
