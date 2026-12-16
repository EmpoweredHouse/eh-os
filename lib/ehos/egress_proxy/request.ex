defmodule Ehos.EgressProxy.Request do
  @moduledoc """
  The bounded request to a host on the internet, through the egress proxy (D-125), as a way out
  (D-160). `Ehos.EgressProxy.request/3` calls it, for `Ehos.DeploymentIdentities.GitHubImpl`,
  `Ehos.DeploymentIdentities.GitHubJWKSImpl` and `Ehos.SignIn.ClientDocumentImpl`. The implementation is `Ehos.EgressProxy.RequestImpl`, chosen at
  compile time with `config :ehos, Ehos.EgressProxy.Request, impl: …`. The tests of those
  implementations stand in for the host with Req.Test's `plug:`, so no test replaces this one.
  """

  @doc """
  Sends `request` once, with a body of at most `max_body_bytes`, through the proxy that `opts`
  name: the answer with its body read, `:too_large`, `:timeout`, or the transport's exception.
  """
  @callback request(request :: keyword(), max_body_bytes :: pos_integer(), opts :: keyword()) ::
              {:ok, Req.Response.t()} | {:error, :too_large | :timeout | Exception.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.EgressProxy.RequestImpl do
  @moduledoc """
  Sends a request over HTTPS with TLS verified: no redirect, no retry, five seconds to connect
  and for each wait, ten seconds in all, and a body no larger than the caller's bound. A redirect
  is given, not followed.

  `request` takes Req's `method:`, `url:`, `headers:`, `auth:`, `form:`, `json:` and `body:`.
  The host's certificate is verified against the public CAs the system holds
  (`:public_key.cacerts_get/0`). `opts` take
  `connect_options: [proxy: …]`, as `Ehos.EgressProxy.request_options/1` gives them, whose
  timeouts are set again here; Req.Test's `plug:`; and a `deadline_ms:` that can only shorten the
  ten seconds. Neither takes an option that lifts a bound.
  """

  @behaviour Ehos.EgressProxy.Request

  alias Ehos.EgressProxy

  @timeout_ms 5_000
  @deadline_ms 10_000

  @impl true
  def request(request, max_body_bytes, opts)
      when is_integer(max_body_bytes) and max_body_bytes > 0 do
    request =
      Keyword.validate!(request, [:url, :auth, :form, :json, :body, method: :get, headers: []])

    url!(request[:url])
    opts = Keyword.validate!(opts, [:plug, :deadline_ms, connect_options: []])

    connect_options =
      proxy(opts[:connect_options]) ++
        [timeout: @timeout_ms, transport_opts: [cacerts: :public_key.cacerts_get()]]

    # `receive_timeout` bounds each wait for data, not the read: a host that sends a byte every
    # few seconds would hold the request for hours. So the whole request has a deadline of its own.
    deadline_ms = deadline_ms(Keyword.get(opts, :deadline_ms, @deadline_ms))
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []
    options = plug ++ request ++ [connect_options: connect_options]
    task = Task.async(fn -> request_once(options, max_body_bytes) end)

    case Task.yield(task, deadline_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _late -> {:error, :timeout}
    end
  end

  defp url!(url) when is_binary(url), do: :ok
  defp url!(_url), do: raise(ArgumentError, "request must name its url: as a string")

  defp deadline_ms(ms) when is_integer(ms) and ms >= 0, do: min(ms, @deadline_ms)

  defp deadline_ms(_ms),
    do: raise(ArgumentError, "deadline_ms must be a non-negative integer of milliseconds")

  defp request_once(options, max_body_bytes) do
    bounds = [
      redirect: false,
      retry: false,
      receive_timeout: @timeout_ms,
      decode_body: false,
      into: &bounded(&1, &2, max_body_bytes)
    ]

    case Req.request(options ++ bounds) do
      {:ok, %Req.Response{body: :too_large}} -> {:error, :too_large}
      {:ok, %Req.Response{} = response} -> {:ok, response}
      {:error, exception} -> {:error, exception}
    end
  end

  # The proxy's address alone is taken; the timeouts of its tunnel are this module's.
  defp proxy(connect_options) do
    case Keyword.validate!(connect_options, [:proxy])[:proxy] do
      nil -> []
      {:http, host, port, _options} -> EgressProxy.request_options({host, port})[:connect_options]
      # Not repeated: its options can hold a proxy's credentials.
      _other -> raise ArgumentError, "connect_options' proxy must be {:http, host, port, options}"
    end
  end

  # The body, kept only while it fits; a larger one ends the request.
  defp bounded({:data, data}, {request, response}, max_body_bytes) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) > max_body_bytes,
      do: {:halt, {request, %{response | body: :too_large}}},
      else: {:cont, {request, %{response | body: body <> data}}}
  end
end
