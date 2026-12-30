defmodule Ehos.ClusterEi do
  @moduledoc """
  A recipient of the role `ei` (D-EI), for test/cluster/recipient_reads_test.exs: its key file made in the
  governance pod (test/support/cluster/ei_recipients.exs), the access token it gets at EHOS's token
  endpoint with `client_credentials` and `private_key_jwt`, as the key file says, and its reads of
  the role at `https://ei.<host>/` through the cluster's ingress (Ehos.ClusterBrowser.at/3).

  Nothing here prints a key, an assertion or a token: a failure message can reach CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterBrowser, only: [at: 3, failure: 1]
  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.ClusterCase
  alias Ehos.Dev.Cluster

  @script "test/support/cluster/ei_recipients.exs"
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  @doc "The role's host at the cluster's ingress."
  @spec host() :: String.t()
  def host, do: "ei." <> Cluster.host()

  @doc "Adds a recipient named `name` and answers its key file, decoded."
  @spec add_recipient!(String.t()) :: map()
  def add_recipient!(name),
    do: ClusterCase.governance_eval!(@script, "EI_RECIPIENTS", action: "add", name: name)

  @doc "Removes the key of `key_file` from its recipient."
  @spec remove_key!(map()) :: map()
  def remove_key!(%{"recipient" => %{"id" => id}, "privateJwk" => %{"kid" => kid}}),
    do:
      ClusterCase.governance_eval!(@script, "EI_RECIPIENTS",
        action: "remove_key",
        id: id,
        kid: kid
      )

  def remove_key!(key_file), do: unreadable!(key_file)

  @doc "Removes the recipient of `key_file`."
  @spec remove_recipient!(map()) :: map()
  def remove_recipient!(%{"recipient" => %{"id" => id}}),
    do: ClusterCase.governance_eval!(@script, "EI_RECIPIENTS", action: "remove", id: id)

  def remove_recipient!(key_file), do: unreadable!(key_file)

  @doc """
  Fails a test on a key file of another shape with the names of its fields alone: a clause that
  does not match would print the file, its private key with it.
  """
  @spec unreadable!(term()) :: no_return()
  def unreadable!(key_file) when is_map(key_file),
    do: flunk("A key file of another shape, with the fields #{inspect(Map.keys(key_file))}")

  def unreadable!(_key_file), do: flunk("A key file that is not a JSON object")

  @doc """
  Posts an assertion signed with `key_file`'s key to its token endpoint, with the form fields
  `extra` (such as `resource`), and answers the status and the decoded body.
  """
  @spec token(map(), map()) :: {pos_integer(), term()}
  def token(key_file, extra \\ %{}) do
    form =
      Map.merge(
        %{
          "grant_type" => "client_credentials",
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion(key_file)
        },
        extra
      )

    case at(Cluster.host(), "/oauth/token",
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: URI.encode_query(form)
         ) do
      {:ok, %Req.Response{status: status, body: body}} -> {status, body}
      {:error, exception} -> flunk("the token endpoint: #{failure(exception)}")
    end
  end

  @doc "An access token for the role, got with `key_file`; fails the test when it is refused."
  @spec token!(map()) :: String.t()
  def token!(key_file) do
    case token(key_file) do
      {200, %{"access_token" => token, "token_type" => "Bearer", "expires_in" => 600}} -> token
      {status, %{"error" => error}} -> flunk("the token endpoint answered #{status} #{error}")
      {status, _body} -> flunk("the token endpoint answered #{status}")
    end
  end

  @doc """
  A `GET` of `path` at the role, with `token` as its bearer when one is given. Answers the
  response.
  """
  @spec get(String.t() | nil, String.t()) :: Req.Response.t()
  def get(token, path) do
    headers = if token, do: [{"authorization", "Bearer " <> token}], else: []

    case at(host(), path, method: :get, headers: headers) do
      {:ok, %Req.Response{} = response} -> response
      {:error, exception} -> flunk("#{host()}: #{failure(exception)}")
    end
  end

  # RFC 7523: `iss` and `sub` the client, `aud` the token endpoint, a fresh `jti`, 60 seconds; the
  # header names the key file's `kid`, which EHOS verifies against that one key.
  defp assertion(%{"clientId" => client, "tokenEndpoint" => endpoint, "privateJwk" => jwk}) do
    now = System.system_time(:second)

    claims = %{
      "iss" => client,
      "sub" => client,
      "aud" => endpoint,
      "iat" => now,
      "exp" => now + 60,
      "jti" => Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false)
    }

    {_jws, compact} =
      jwk
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(%{"alg" => "EdDSA", "kid" => jwk["kid"]}, claims)
      |> JOSE.JWS.compact()

    compact
  end

  defp assertion(key_file), do: unreadable!(key_file)
end
