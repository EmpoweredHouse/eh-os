defmodule Ehos.Licensing.Client do
  @moduledoc """
  The calls an installation makes to the license server (D-212, `docs/licensing-protocol.md`):
  asking for a code, polling for the license, and sending a report. Each goes through the egress
  proxy, as `Ehos.EgressProxy.request/3` sends it: the public CAs, no redirect, ten seconds and
  1 MiB at most. Whatever a call ends in, the licenses the installation holds stay in force.

  A way out (D-160): a test stubs `Ehos.Licensing.ClientMock`, or stubs it with
  `Ehos.Licensing.ClientImpl` and passes Req.Test's `plug:` in `opts`. The implementation is
  chosen at compile time with `config :ehos, Ehos.Licensing.Client, impl: …`.
  """

  @typedoc """
  Why a call brought nothing: `:timeout`, no whole answer within ten seconds; `:too_large`, an
  answer over 1 MiB; `:unreachable`, the connection failed or was refused; `:malformed`, an
  answer that is not what the protocol says; `{:status, status}`, an HTTP status the protocol does
  not name; `{:refused, code}`, the server's own `400` with its `error` code.
  """
  @type error ::
          :timeout
          | :too_large
          | :unreachable
          | :malformed
          | {:status, pos_integer()}
          | {:refused, String.t()}

  @typedoc "The answer to a request for a code (RFC 8628)."
  @type device_authorization :: %{
          device_code: String.t(),
          user_code: String.t(),
          verification_uri: String.t(),
          verification_uri_complete: String.t() | nil,
          expires_in: pos_integer(),
          interval: pos_integer()
        }

  @typedoc """
  The answer to a report: the licenses and the statements that revoke a key, as tokens, and the
  revoked licenses, each with its `exp`, `nil` for a CE license.
  """
  @type answer :: %{
          licenses: [String.t()],
          revoked_licenses: [%{jti: String.t(), exp: integer() | nil}],
          revoked_keys: [String.t()]
        }

  @doc """
  `POST /oauth/device_authorization` at `server` with `form`, the fields of a request for a code.
  `opts` take `proxy:` (`Ehos.EgressProxy.configured/0` by default) and Req.Test's `plug:`.
  """
  @callback device_authorization(server :: String.t(), form :: map(), opts :: keyword()) ::
              {:ok, device_authorization()} | {:error, error()}

  @doc """
  `POST /oauth/token` at `server` with `form`, a poll for the license: the license as a token,
  or the server's refusal, such as `{:refused, "authorization_pending"}`.
  """
  @callback token(server :: String.t(), form :: map(), opts :: keyword()) ::
              {:ok, String.t()} | {:error, error()}

  @doc "`POST /api/v1/reports` at `server` with `report`, the signed report, as its body."
  @callback report(server :: String.t(), report :: String.t(), opts :: keyword()) ::
              {:ok, answer()} | {:error, error()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Licensing.ClientImpl do
  @moduledoc """
  The calls to the license server over HTTPS through the egress proxy, each bounded by
  `Ehos.EgressProxy.request/3`, and each answer read as `docs/licensing-protocol.md` says.
  """

  @behaviour Ehos.Licensing.Client

  alias Ehos.EgressProxy

  # D-212: the most of an answer the installation reads.
  @max_body_bytes 1_048_576

  # The bounds of what an answer may hold (`docs/licensing-protocol.md`, "Bounds of a call"): a
  # server, compromised or wrong, makes no more work and no more rows than these.
  @max_expires_in 3_600
  @max_interval 60
  @max_user_code 32
  @max_uri 2_048
  @max_licenses 32
  @max_revoked_licenses 256
  @max_revoked_keys 8
  @max_jti 128

  @impl true
  def device_authorization(server, form, opts) do
    with {:ok, body} <- call(server, "/oauth/device_authorization", [form: form], opts) do
      device_code(body)
    end
  end

  @impl true
  def token(server, form, opts) do
    with {:ok, body} <- call(server, "/oauth/token", [form: form], opts) do
      license(body)
    end
  end

  @impl true
  def report(server, report, opts) do
    request = [body: report, headers: [{"content-type", "application/jwt"}]]

    with {:ok, body} <- call(server, "/api/v1/reports", request, opts) do
      answer(body)
    end
  end

  defp call(server, path, request, opts) do
    opts = Keyword.validate!(opts, [:plug, proxy: EgressProxy.configured()])
    headers = [{"accept", "application/json"} | Keyword.get(request, :headers, [])]

    request =
      [method: :post, url: server <> path] ++ Keyword.put(request, :headers, headers)

    request_opts =
      EgressProxy.request_options(opts[:proxy]) ++
        if(opts[:plug], do: [plug: opts[:plug]], else: [])

    request
    |> EgressProxy.request(@max_body_bytes, request_opts)
    |> answered()
  end

  defp answered({:ok, %Req.Response{status: status, body: body}}) when status in [200, 400],
    do: decoded(status, body)

  defp answered({:ok, %Req.Response{status: status}}), do: {:error, {:status, status}}
  defp answered({:error, reason}) when reason in [:timeout, :too_large], do: {:error, reason}
  defp answered({:error, %{reason: :timeout}}), do: {:error, :timeout}
  defp answered({:error, _exception}), do: {:error, :unreachable}

  defp decoded(status, body) do
    case {status, Jason.decode(body)} do
      {200, {:ok, %{} = body}} -> {:ok, body}
      {400, {:ok, %{"error" => code}}} when is_binary(code) -> {:error, {:refused, code}}
      _other -> {:error, :malformed}
    end
  end

  defp device_code(
         %{
           "device_code" => device_code,
           "user_code" => user_code,
           "verification_uri" => uri,
           "expires_in" => expires_in
         } = body
       )
       when is_binary(device_code) and byte_size(device_code) <= @max_uri and
              is_binary(user_code) and byte_size(user_code) <= @max_user_code and
              is_integer(expires_in) and expires_in in 1..@max_expires_in do
    complete = body["verification_uri_complete"]
    # RFC 8628: 5 seconds when the server names none.
    interval = Map.get(body, "interval", 5)

    if address?(uri) and (is_nil(complete) or address?(complete)) and is_integer(interval) and
         interval in 1..@max_interval do
      {:ok,
       %{
         device_code: device_code,
         user_code: user_code,
         verification_uri: uri,
         verification_uri_complete: complete,
         expires_in: expires_in,
         interval: interval
       }}
    else
      {:error, :malformed}
    end
  end

  defp device_code(_body), do: {:error, :malformed}

  defp license(%{"access_token" => token}) when is_binary(token), do: {:ok, token}
  defp license(_body), do: {:error, :malformed}

  defp answer(%{"licenses" => licenses, "revoked_licenses" => revoked, "revoked_keys" => keys})
       when is_list(licenses) and length(licenses) <= @max_licenses and is_list(revoked) and
              length(revoked) <= @max_revoked_licenses and is_list(keys) and
              length(keys) <= @max_revoked_keys do
    if Enum.all?(licenses ++ keys, &is_binary/1) and Enum.all?(revoked, &revoked?/1) do
      {:ok,
       %{
         licenses: licenses,
         revoked_licenses: Enum.map(revoked, &%{jti: &1["jti"], exp: &1["exp"]}),
         revoked_keys: keys
       }}
    else
      {:error, :malformed}
    end
  end

  defp answer(_body), do: {:error, :malformed}

  defp revoked?(%{"jti" => jti} = revoked) when is_binary(jti) and byte_size(jti) <= @max_jti,
    do: is_integer(revoked["exp"]) or not is_map_key(revoked, "exp")

  defp revoked?(_revoked), do: false

  # The address a person is told to open: `https`, with a host, and bounded.
  defp address?(uri) when is_binary(uri) and byte_size(uri) <= @max_uri,
    do: match?(%URI{scheme: "https", host: host} when host not in [nil, ""], URI.parse(uri))

  defp address?(_uri), do: false
end
