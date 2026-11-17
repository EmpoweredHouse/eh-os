defmodule Ehos.Gateway.Governance do
  @moduledoc """
  The data gateway's two calls to the governance plane's internal listener (D-149): resolving a
  tunnel a client opens, and the replica's check every fifteen seconds. Each presents the
  gateway's projected service-account token, read from its file at each call, since the kubelet
  renews it there, and verifies the listener against the CA the chart names.

  A behaviour, so the gateway's tests need no governance plane (`Ehos.Gateway.GovernanceMock`);
  the implementation is `Ehos.Gateway.GovernanceImpl`, chosen at compile time with
  `config :ehos, Ehos.Gateway.Governance, impl: …` (D-160). A call that gets no answer within
  ten seconds, longer than a review of the gateway's token and the listener's own bound on its
  queries, is `{:error, :unavailable}`.
  """

  alias Ehos.Gateway.Settings

  @typedoc "Where a resolved tunnel goes, and until when."
  @type target :: %{host: String.t(), port: :inet.port_number(), expires_at: DateTime.t()}

  @typedoc "A tunnel as a check reports it."
  @type tunnel :: %{tunnel: String.t(), session: String.t()}

  @doc """
  Resolves the tunnel `tunnel` for the session `session`, whose client presented the key with
  `fingerprint`, the SHA-256 of its `SubjectPublicKeyInfo`.
  """
  @callback resolve(
              Settings.t(),
              session :: String.t(),
              fingerprint :: binary(),
              tunnel :: String.t()
            ) ::
              {:ok, target()}
              | {:error, :refused | :too_many | :unavailable | {:ended, String.t()}}

  @doc """
  Reports the replica's open tunnels and the closes not acknowledged yet, as they were at `as_of`
  by the replica's clock, which orders its reports; answers the sessions whose tunnels close, with
  their end reasons, and the closes acknowledged.
  """
  @callback check(Settings.t(), open :: [tunnel()], closed :: [tunnel()], as_of :: DateTime.t()) ::
              {:ok, %{close: [{String.t(), String.t()}], acknowledged: [String.t()]}}
              | {:error, :unavailable}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Gateway.GovernanceImpl do
  @moduledoc "`Ehos.Gateway.Governance` over HTTPS with `Req`."

  @behaviour Ehos.Gateway.Governance

  @timeout 10_000

  @impl true
  def resolve(settings, session, fingerprint, tunnel) do
    body = %{
      session: session,
      key: Base.encode64(fingerprint),
      replica: settings.replica,
      tunnel: tunnel
    }

    case post(settings, "/internal/v1/tunnels", body) do
      {:ok, 200, %{"target" => %{"host" => host, "port" => port}, "expiresAt" => expires_at}} ->
        target(host, port, expires_at)

      {:ok, 403, _body} ->
        {:error, :refused}

      {:ok, 429, _body} ->
        {:error, :too_many}

      {:ok, 409, %{"endReason" => reason}} when is_binary(reason) ->
        {:error, {:ended, reason}}

      _other ->
        {:error, :unavailable}
    end
  end

  defp target(host, port, expires_at) when is_binary(host) and is_integer(port) do
    case DateTime.from_iso8601(expires_at) do
      {:ok, at, _offset} -> {:ok, %{host: host, port: port, expires_at: at}}
      _invalid -> {:error, :unavailable}
    end
  end

  defp target(_host, _port, _expires_at), do: {:error, :unavailable}

  @impl true
  def check(settings, open, closed, as_of) do
    body = %{replica: settings.replica, open: open, closed: closed, asOf: as_of}

    case post(settings, "/internal/v1/checks", body) do
      {:ok, 200, %{"close" => close, "acknowledged" => acknowledged}}
      when is_list(close) and is_list(acknowledged) ->
        {:ok,
         %{
           close: for(%{"session" => s, "endReason" => r} <- close, do: {s, r}),
           acknowledged: Enum.filter(acknowledged, &is_binary/1)
         }}

      _other ->
        {:error, :unavailable}
    end
  end

  # The token's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  defp post(settings, path, body) do
    with {:ok, token} <- File.read(settings.token_file),
         {:ok, %Req.Response{status: status, body: answer}} <-
           Req.post(settings.governance <> path,
             json: body,
             auth: {:bearer, String.trim(token)},
             receive_timeout: @timeout,
             connect_options: [
               timeout: @timeout,
               transport_opts: [cacertfile: settings.governance_ca, versions: [:"tlsv1.3"]]
             ],
             retry: false
           ) do
      {:ok, status, answer}
    end
  end
end
