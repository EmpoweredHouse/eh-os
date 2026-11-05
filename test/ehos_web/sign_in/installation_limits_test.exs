defmodule EhosWeb.SignIn.InstallationLimitsTest do
  # D-113: the authorization endpoint holds a sign-in to the installation's absolute limit, not
  # D-66's twelve hours. Not async: the limits are the application's environment, which every
  # sign-in test reads.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock}

  @moduletag evidence: "D-113"

  # RFC 7636 §4.1: 43 to 128 unreserved characters.
  @verifier String.duplicate("v", 43)
  @month %{absolute: 30 * 86_400, idle: 14 * 86_400}

  setup do
    previous = Elixir.Application.get_env(:ehos, Client)
    Elixir.Application.put_env(:ehos, Client, workload_limits: @month)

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
    address = "https://#{name}.#{production.name}.ehos.test"

    client = %Client{
      client_id: own,
      redirect_uri: address <> "/auth/ehos/callback",
      post_logout_redirect_uri: address <> "/",
      jwks: %{"keys" => []},
      own: own,
      resources: %{address => own}
    }

    mock_fetch(%{own => client})

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, version.application_id, production.id}
    )

    %{client: client, grace: grace}
  end

  defp authorize(context, authenticated_at) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    query = %{
      "response_type" => "code",
      "client_id" => context.client.client_id,
      "redirect_uri" => context.client.redirect_uri,
      "scope" => "openid",
      "state" => "the-state",
      "nonce" => "the-nonce",
      "code_challenge" => challenge,
      "code_challenge_method" => "S256",
      "prompt" => "none"
    }

    build_conn()
    |> log_in_person(context.grace, token_authenticated_at: authenticated_at)
    |> get("/oauth/authorize?" <> URI.encode_query(query))
    |> redirected_to(302)
    |> URI.parse()
    |> Map.get(:query)
    |> URI.decode_query()
  end

  defp ago(seconds), do: DateTime.add(DateTime.utc_now(:second), -seconds)

  test "a sign-in past D-66's twelve hours still gets a code within the installation's limit",
       context do
    assert %{"code" => _code} = authorize(context, ago(13 * 3600))
    assert %{"code" => _code} = authorize(context, ago(29 * 86_400))
  end

  test "a sign-in past the installation's absolute limit signs the person in again", context do
    assert %{"error" => "login_required"} = authorize(context, ago(30 * 86_400 + 60))
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(Ehos.SignIn.ClientsMock, :fetch, &Map.fetch(clients, &1))
end
