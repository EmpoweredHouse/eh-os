defmodule Ehos.DeploymentIdentities.GitHubJWKS do
  @moduledoc """
  The fetch of the keys GitHub Actions signs its OIDC tokens with (D-110), as a way out, so the
  tests of `Ehos.DeploymentIdentities.GitHubKeys` say what GitHub answers
  (`Ehos.DeploymentIdentities.GitHubJWKSMock`, D-160). The implementation is
  `Ehos.DeploymentIdentities.GitHubJWKSImpl`, chosen at compile time with
  `config :ehos, Ehos.DeploymentIdentities.GitHubJWKS, impl: …`.
  """

  @doc """
  Fetches the key set once: its RSA keys for signing by `kid`, and how long it may be kept, in
  milliseconds. `opts` take `connect_options: [proxy: …]`, the egress proxy (D-125).
  """
  @callback fetch(opts :: keyword()) ::
              {:ok, %{optional(String.t()) => JOSE.JWK.t()}, pos_integer()} | {:error, term()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DeploymentIdentities.GitHubJWKSImpl do
  @moduledoc """
  Fetches the keys from one fixed address, never discovered: TLS verified, no redirect, five
  seconds to connect and five to answer, and a body of at most 64 KiB. Only RSA keys for signing
  are kept, and one that does not read as a key is left out. The set may be kept for what its
  `Cache-Control: max-age` says, between a minute and an hour; an hour without one.

  `fetch/1` takes, beside the proxy, Req.Test's `plug:` for its own test, and nothing that lifts a
  bound.
  """

  @behaviour Ehos.DeploymentIdentities.GitHubJWKS

  @url "https://token.actions.githubusercontent.com/.well-known/jwks"
  @max_body_bytes 65_536
  @timeout_ms 5_000
  @refresh_ms :timer.hours(1)
  @min_refresh_ms :timer.minutes(1)

  @impl true
  def fetch(opts) do
    opts = Keyword.validate!(opts, [:plug, :connect_options])
    proxy = opts |> Keyword.get(:connect_options, []) |> Keyword.take([:proxy])
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    # The caller's options first, the bounds after them, so none is lifted.
    options =
      plug ++
        [
          url: @url,
          redirect: false,
          retry: false,
          receive_timeout: @timeout_ms,
          connect_options: proxy ++ [timeout: @timeout_ms],
          decode_body: false,
          into: &bounded/2
        ]

    case Req.get(options) do
      {:ok, %Req.Response{status: 200, body: body} = response} when is_binary(body) ->
        key_set(body, response)

      {:ok, %Req.Response{status: status}} ->
        {:error, {:status, status}}

      {:error, exception} ->
        {:error, exception}
    end
  end

  defp key_set(body, response) do
    case Jason.decode(body) do
      {:ok, %{"keys" => keys}} when is_list(keys) ->
        {:ok, signing_keys(keys), max_age(response)}

      _not_a_set ->
        {:error, :not_a_key_set}
    end
  end

  # The body, kept only while it fits; a larger one ends the request.
  defp bounded({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) > @max_body_bytes,
      do: {:halt, {request, %{response | status: 413, body: ""}}},
      else: {:cont, {request, %{response | body: body <> data}}}
  end

  defp signing_keys(keys) do
    for %{"kty" => "RSA", "kid" => kid} = key <- keys,
        is_binary(kid),
        Map.get(key, "use", "sig") == "sig",
        Map.get(key, "alg", "RS256") == "RS256",
        {:ok, jwk} <- [jwk(key)],
        into: %{} do
      {kid, jwk}
    end
  end

  # A key that does not read as one is left out, not the set.
  defp jwk(key) do
    {:ok, JOSE.JWK.from_map(Map.take(key, ["kty", "n", "e", "kid"]))}
  rescue
    _exception -> :error
  end

  # `Cache-Control: max-age`, clamped between a minute and an hour; an hour without one.
  defp max_age(response) do
    seconds =
      response
      |> Req.Response.get_header("cache-control")
      |> Enum.find_value(fn value ->
        case Regex.run(~r/max-age=(\d{1,9})/, value) do
          [_, seconds] -> String.to_integer(seconds)
          nil -> nil
        end
      end)

    case seconds do
      nil -> @refresh_ms
      seconds -> seconds |> :timer.seconds() |> max(@min_refresh_ms) |> min(@refresh_ms)
    end
  end
end
