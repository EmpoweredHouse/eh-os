defmodule EhosWeb.SignInFlow do
  @moduledoc """
  A client of sign-in, as tests drive it through EHOS's endpoints (D-64, D-66): a code from the
  authorization endpoint for a person signed in to the console, its exchange, a renewal, each with
  the client's assertion. Shared, so that the tests of the flow and its races cannot drift apart.

  `context` holds the client (`client`, an `Ehos.SignIn.Client`), its signing key (`key`) and the
  person a code is for when none is named (`grace`).
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import EhosWeb.ConnCase, only: [log_in_person: 2]
  import Phoenix.ConnTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Ehos.Credentials

  @endpoint EhosWeb.Endpoint

  @verifier String.duplicate("v", 43)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  @doc "The PKCE verifier every code here is asked for with."
  def verifier, do: @verifier

  @doc """
  The client's assertion for the token endpoint, with `overrides` merged into its claims; `:key`
  among them signs it with another key.
  """
  def assertion(context, overrides) do
    # At the time the test says it is, as EHOS reads it.
    now = Ehos.Clock.unix_now()

    claims =
      Map.merge(
        %{
          "iss" => context.client.client_id,
          "sub" => context.client.client_id,
          "aud" => Credentials.issuer() <> "/oauth/token",
          "jti" => Ecto.UUID.generate(),
          "iat" => now,
          "exp" => now + 60
        },
        overrides
      )

    {_modules, map} = JOSE.JWK.to_map(Map.get(overrides, :key, context.key))

    {:ok, token, _claims} =
      Joken.encode_and_sign(Map.delete(claims, :key), Joken.Signer.create("Ed25519", map))

    token
  end

  @doc "The token request's parameters that authenticate the client."
  def client_auth(context, overrides \\ %{}),
    do: %{
      "client_assertion_type" => @assertion_type,
      "client_assertion" => assertion(context, overrides)
    }

  @doc """
  A code, as the authorization endpoint gives it to `person` (`context.grace` when nil) signed in,
  with `extra` in the request; `"resource"` in it may be a list, sent once per value.
  """
  def code(context, person \\ nil, extra \\ %{}) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    query =
      %{
        "response_type" => "code",
        "client_id" => context.client.client_id,
        "redirect_uri" => context.client.redirect_uri,
        "scope" => "openid",
        "state" => "the-state",
        "nonce" => "the-nonce",
        "code_challenge" => challenge,
        "code_challenge_method" => "S256"
      }
      |> Map.merge(Map.drop(extra, ["resource"]))
      |> URI.encode_query()
      |> then(fn query ->
        Enum.reduce(
          List.wrap(extra["resource"]),
          query,
          &(&2 <> "&resource=" <> URI.encode_www_form(&1))
        )
      end)

    conn =
      build_conn() |> log_in_person(person || context.grace) |> get("/oauth/authorize?" <> query)

    %{"code" => code} =
      conn |> redirected_to(302) |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    code
  end

  @doc "A request to the token endpoint with `params`."
  def token(params), do: form(build_conn(), "/oauth/token", params)

  @doc "What a client sends: a form body (RFC 6749 §3.2)."
  def form(conn, path, params) do
    conn
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(path, URI.encode_query(params))
  end

  @doc "The client exchanges `code`, with `extra` in the request."
  def exchange(context, code, extra \\ %{}) do
    context
    |> client_auth()
    |> Map.merge(%{
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => context.client.redirect_uri,
      "code_verifier" => @verifier
    })
    |> Map.merge(extra)
    |> token()
  end

  @doc "The body of a successful exchange of a code for `person` (`context.grace` when nil)."
  def signed_in(context, person \\ nil),
    do: context |> exchange(code(context, person)) |> json_response(200)

  @doc "The client renews with `refresh_token`, with `extra` in the request."
  def refresh(context, refresh_token, extra \\ %{}) do
    context
    |> client_auth()
    |> Map.merge(%{"grant_type" => "refresh_token", "refresh_token" => refresh_token})
    |> Map.merge(extra)
    |> token()
  end
end
