defmodule Ehos.Mcp.Applications do
  @moduledoc """
  The `mcp` role's calls to an application, at its own address and route, with the person's
  credential to it, as `ehosctl` calls them (D-214): the application's engine decides each call.

  A behaviour, so the role's tests need no application (`Ehos.Mcp.ApplicationsMock`); the
  implementation is `Ehos.Mcp.ApplicationsImpl`, chosen at compile time with
  `config :ehos, Ehos.Mcp.Applications, impl: …` (D-160). A call is `{:error, :unavailable}` when
  it waits more than 15 seconds for the next part of an answer, or is still reading the answer
  after 30 seconds, and `{:error, :too_large}` when the application answers a success of more than 256 KiB.
  """

  alias Ehos.Mcp.Settings

  @typedoc "A query's arguments, as the application reads them from the query string."
  @type pairs :: [{String.t(), String.t()}]

  @doc """
  Runs the query `capability` of the application at `address` with `pairs`, and answers the
  application's status and body.
  """
  @callback query(
              Settings.t(),
              address :: String.t(),
              capability :: String.t(),
              pairs(),
              credential :: String.t()
            ) :: {:ok, pos_integer(), term()} | {:error, :unavailable | :too_large}

  @doc """
  Sends the command or recording `capability` of the application at `address` with `input`, and
  `key` as its idempotency key where one is given, and answers the application's status and body.
  """
  @callback command(
              Settings.t(),
              address :: String.t(),
              kind :: :command | :record,
              capability :: String.t(),
              input :: map(),
              key :: String.t() | nil,
              credential :: String.t()
            ) :: {:ok, pos_integer(), term()} | {:error, :unavailable | :too_large}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Mcp.ApplicationsImpl do
  @moduledoc "`Ehos.Mcp.Applications` over HTTPS with `Req`."

  @behaviour Ehos.Mcp.Applications

  @timeout 15_000
  # An answer sent a little at a time is still read for no longer than this.
  @deadline 30_000
  # What the role reads of one answer; the model reads less (`Ehos.Mcp.Tools`).
  @max_body 262_144

  @impl true
  def query(_settings, address, capability, pairs, credential) do
    called(credential,
      method: :get,
      url: address <> "/api/queries/" <> path(capability),
      params: pairs
    )
  end

  @impl true
  def command(_settings, address, kind, capability, input, key, credential) do
    route = if kind == :record, do: "/api/records/", else: "/api/commands/"

    called(credential,
      method: :post,
      url: address <> route <> path(capability),
      json: input,
      headers: if(key, do: [{"idempotency-key", key}], else: [])
    )
  end

  defp path(capability), do: URI.encode(capability, &URI.char_unreserved?/1)

  # D-229: every pod reaches the ingress controller as one address, which it holds to 64
  # connections, so a call keeps no connection open: a pod holds at most its 8 calls' connections.
  defp called(credential, request) do
    options =
      Keyword.update(
        request,
        :headers,
        [{"connection", "close"}],
        &[{"connection", "close"} | &1]
      ) ++
        [
          auth: {:bearer, credential},
          receive_timeout: @timeout,
          # The whole call, its status line and headers included.
          request_timeout: @deadline,
          # The role's own pool, which holds the CA (`Ehos.Mcp.applications_pool/1`).
          finch: [name: Ehos.Mcp.ApplicationsPool],
          redirect: false,
          retry: false,
          decode_body: false,
          into: &bounded/2
        ]

    case Req.request(options) do
      {:ok, %Req.Response{status: status, body: body}} -> decoded(status, body)
      {:error, _reason} -> {:error, :unavailable}
    end
  rescue
    # Finch raises, rather than answers, when no connection of the pool frees up in time.
    _no_connection in RuntimeError -> {:error, :unavailable}
  end

  # Stops reading past the bound, so an application cannot fill the role's memory.
  defp bounded({:data, data}, {request, response}) do
    body = response.body <> data

    if byte_size(body) > @max_body,
      do: {:halt, {request, %{response | body: :unread}}},
      else: {:cont, {request, %{response | body: body}}}
  end

  # Too large to read: a success is said as one, a refusal by its status alone.
  defp decoded(status, :unread) when status in 200..299, do: {:error, :too_large}
  defp decoded(status, :unread), do: {:ok, status, %{"error" => "an answer larger than 256 KiB"}}

  defp decoded(status, body) do
    case Jason.decode(body) do
      {:ok, answer} -> {:ok, status, answer}
      {:error, _not_json} -> {:error, :unavailable}
    end
  end
end
