defmodule Ehos.EgressProxy do
  @moduledoc """
  The egress proxy through which the governance plane reaches the internet (D-125): its address,
  which `config/runtime.exs` reads once from `EHOS_EGRESS_PROXY`, and the request options that
  send a fetch through it, a `CONNECT` tunnel inside which TLS is still verified against the
  host's name. GitHub's keys, GitHub's sign-in and an AI assistant's client document go through
  it alike; each process that fetches takes the proxy as a start option, this configuration its
  default.

  `request/3` is the one call each of them makes: no redirect, no retry, five seconds to connect
  and for each wait, ten seconds in all, and a body no larger than the caller's bound.
  """

  use Boundary

  @tunnel_timeout_ms 5_000
  @timeout_ms 5_000
  @deadline_ms 10_000

  @typedoc "The proxy's host and port, as the chart names it."
  @type t :: {host :: String.t(), port :: 1..65_535}

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `proxy:`, the host and port `EHOS_EGRESS_PROXY` names, or `nil`
  where the chart runs no proxy. Raises `ArgumentError` when it is not `host:port`, without the
  value, so the node does not start without the proxy it was given.

      iex> Ehos.EgressProxy.from_env!(%{})
      [proxy: nil]
      iex> Ehos.EgressProxy.from_env!(%{"EHOS_EGRESS_PROXY" => "proxy.example:3128"})
      [proxy: {"proxy.example", 3128}]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [proxy: t() | nil]
  def from_env!(env), do: [proxy: parse!(env["EHOS_EGRESS_PROXY"])]

  defp parse!(nil), do: nil

  defp parse!(address) do
    with [host, port] <- String.split(address, ":"),
         true <- Regex.match?(~r/\A[a-z0-9.-]+\z/i, host),
         true <- Regex.match?(~r/\A[0-9]{1,5}\z/, port),
         {port, ""} when port in 1..65_535 <- Integer.parse(port) do
      {host, port}
    else
      _not_an_address -> raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port"
    end
  end

  @doc "The proxy this node was configured with, the default of each process that fetches."
  @spec configured() :: t() | nil
  def configured, do: :ehos |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:proxy)

  @doc """
  The request options that send a fetch through `proxy`, for Req's `connect_options`; none where
  there is no proxy.

      iex> Ehos.EgressProxy.request_options(nil)
      []
  """
  @spec request_options(t() | nil) :: keyword()
  def request_options(nil), do: []

  def request_options({host, port}),
    do: [
      connect_options: [
        proxy:
          {:http, host, port,
           [transport_opts: [timeout: @tunnel_timeout_ms], tunnel_timeout: @tunnel_timeout_ms]}
      ]
    ]

  @doc """
  Sends `request` (Req's `method:`, `url:`, `headers:`, `auth:`, `form:` or `json:`) once, and
  gives the answer with its body read, a binary of at most `max_body_bytes`. A redirect is given,
  not followed.

  `opts` take `connect_options: [proxy: …]`, as `request_options/1` gives them, Req.Test's
  `plug:`, and a `deadline_ms:` that can only shorten the ten seconds. Neither argument takes an
  option that lifts a bound.

  `{:error, :too_large}` when the body passes the bound, `{:error, :timeout}` past the deadline,
  and the transport's exception when the host or the proxy does not answer.
  """
  @spec request(keyword(), pos_integer(), keyword()) ::
          {:ok, Req.Response.t()} | {:error, :too_large | :timeout | Exception.t()}
  def request(request, max_body_bytes, opts) do
    request = Keyword.validate!(request, [:url, :auth, :form, :json, method: :get, headers: []])
    opts = Keyword.validate!(opts, [:plug, :connect_options, :deadline_ms])
    # `receive_timeout` bounds each wait for data, not the read: a host that sends a byte every
    # few seconds would hold the request for hours. So the whole request has a deadline of its own.
    deadline_ms = min(Keyword.get(opts, :deadline_ms, @deadline_ms), @deadline_ms)
    task = Task.async(fn -> request_once(request, max_body_bytes, opts) end)

    case Task.yield(task, deadline_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _late -> {:error, :timeout}
    end
  end

  defp request_once(request, max_body_bytes, opts) do
    proxy = opts |> Keyword.get(:connect_options, []) |> Keyword.take([:proxy])
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    options =
      plug ++
        request ++
        [
          redirect: false,
          retry: false,
          receive_timeout: @timeout_ms,
          connect_options: proxy ++ [timeout: @timeout_ms],
          decode_body: false,
          into: &bounded(&1, &2, max_body_bytes)
        ]

    case Req.request(options) do
      {:ok, %Req.Response{body: :too_large}} -> {:error, :too_large}
      {:ok, %Req.Response{} = response} -> {:ok, response}
      {:error, exception} -> {:error, exception}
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
