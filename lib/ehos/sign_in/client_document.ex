defmodule Ehos.SignIn.ClientDocument do
  @moduledoc """
  The fetch of an AI assistant's Client ID Metadata Document from the URL the installation lists
  (D-214), and of the JWK Set at the `jwks_uri` such a document names (D-219), as a way out, so
  the tests of `Ehos.SignIn.AssistantClients` say what a client's host answers
  (`Ehos.SignIn.ClientDocumentMock`, D-160). The implementation is
  `Ehos.SignIn.ClientDocumentImpl`, chosen at compile time with
  `config :ehos, Ehos.SignIn.ClientDocument, impl: …`.
  """

  @typedoc "Why a document was not fetched: its status, a body too large or not JSON, or the network."
  @type failure :: {:status, pos_integer()} | :too_large | :not_json | :unreachable

  @doc """
  Fetches the document, or the JWK Set, at `url` once: the decoded JSON object, and how long it
  may be kept, in milliseconds. `opts` take `connect_options: [proxy: …]`, the egress proxy
  (D-125).
  """
  @callback fetch(url :: String.t(), opts :: keyword()) ::
              {:ok, map(), pos_integer()} | {:error, failure()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @tunnel_timeout_ms 5_000

  @doc """
  The options that send a fetch through the egress proxy at `address`, `host:port`, as the chart
  names it (D-125): a `CONNECT` tunnel to the client's host, inside which TLS is still verified
  against its name. None where the chart runs no proxy.
  """
  @spec proxy_options(String.t() | nil) :: keyword()
  def proxy_options(nil), do: []

  def proxy_options(address) when is_binary(address) do
    [host, port] = String.split(address, ":")

    [
      connect_options: [
        proxy:
          {:http, host, String.to_integer(port),
           [transport_opts: [timeout: @tunnel_timeout_ms], tunnel_timeout: @tunnel_timeout_ms]}
      ]
    ]
  end

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.SignIn.ClientDocumentImpl do
  @moduledoc """
  Fetches a client's document or its keys: HTTPS with TLS verified, no redirect, no retry, five
  seconds to connect, ten seconds in all, and a body of at most 5 KiB, as the Client ID Metadata
  Document draft suggests; a JWK Set of a few RSA keys fits. It may be kept for what its
  `Cache-Control: max-age` says, between a minute and a day; an hour without one.

  `fetch/2` takes, beside the proxy, Req.Test's `plug:` and a shorter `deadline_ms:` for its own
  test, and nothing that lifts a bound.
  """

  @behaviour Ehos.SignIn.ClientDocument

  @max_body_bytes 5_120
  @timeout_ms 5_000
  @deadline_ms 10_000
  @default_ms :timer.hours(1)
  @min_ms :timer.minutes(1)
  @max_ms :timer.hours(24)

  @impl true
  def fetch(url, opts) do
    # `receive_timeout` bounds each wait for data, not the read: a host that sends a byte every few
    # seconds would hold the request for hours. So the whole fetch has a deadline of its own.
    opts = Keyword.validate!(opts, [:plug, :connect_options, :deadline_ms])
    deadline_ms = min(Keyword.get(opts, :deadline_ms, @deadline_ms), @deadline_ms)
    task = Task.async(fn -> fetch_once(url, opts) end)

    case Task.yield(task, deadline_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _late -> {:error, :unreachable}
    end
  end

  defp fetch_once(url, opts) do
    proxy = opts |> Keyword.get(:connect_options, []) |> Keyword.take([:proxy])
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    # The caller's options first, the bounds after them, so none is lifted.
    options =
      plug ++
        [
          url: url,
          headers: [accept: "application/json"],
          redirect: false,
          retry: false,
          receive_timeout: @timeout_ms,
          connect_options: proxy ++ [timeout: @timeout_ms],
          decode_body: false,
          into: &bounded/2
        ]

    case Req.get(options) do
      {:ok, %Req.Response{status: 200, body: body} = response} when is_binary(body) ->
        document(body, response)

      {:ok, %Req.Response{status: 413, body: ""}} ->
        {:error, :too_large}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:status, status}}

      {:error, _exception} ->
        {:error, :unreachable}
    end
  end

  defp document(body, response) do
    case Jason.decode(body) do
      {:ok, %{} = document} -> {:ok, document, max_age(response)}
      _not_an_object -> {:error, :not_json}
    end
  end

  # The body, kept only while it fits; a larger one ends the request.
  defp bounded({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) > @max_body_bytes,
      do: {:halt, {request, %{response | status: 413, body: ""}}},
      else: {:cont, {request, %{response | body: body <> data}}}
  end

  # `Cache-Control: max-age`, clamped between a minute and a day (D-214); an hour without one.
  defp max_age(response) do
    response
    |> Req.Response.get_header("cache-control")
    |> Enum.find_value(&max_age_seconds/1)
    |> clamped()
  end

  defp max_age_seconds(value) do
    case Regex.run(~r/max-age=(\d{1,9})/, value) do
      [_, seconds] -> String.to_integer(seconds)
      nil -> nil
    end
  end

  defp clamped(nil), do: @default_ms
  defp clamped(seconds), do: seconds |> :timer.seconds() |> max(@min_ms) |> min(@max_ms)
end
