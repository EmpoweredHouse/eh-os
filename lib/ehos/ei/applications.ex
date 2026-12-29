defmodule Ehos.Ei.Applications do
  @moduledoc """
  The `ei` role's call to an application: its export query, `ehos_export`, at the application's
  own address, with the system credential the governance plane issued for one read
  (`Ehos.Ei.Governance`), as the `mcp` role calls a query (`Ehos.Mcp.Applications`). The
  application's engine decides the call.

  A behaviour, so the role's tests need no application (`Ehos.Ei.ApplicationsMock`); the
  implementation is `Ehos.Ei.ApplicationsImpl`, chosen at compile time with
  `config :ehos, Ehos.Ei.Applications, impl: …` (D-160). A call is `{:error, :unavailable}` when
  it waits more than 15 seconds for the next part of an answer, or is still reading the answer
  after 30 seconds, and `{:error, :too_large}` when the application answers a success of more than
  2 MiB: the application cuts a page at about 1 MiB of rows, so twice that is room for the rest.
  An answer comes as its text, which `Ehos.Ei.Views` reads within the role's bound of memory
  (`Ehos.Ei.Bounded`): a text of tiny objects takes many times its size once it is read.
  """

  @typedoc "The query's arguments, as the application reads them from the query string."
  @type pairs :: [{String.t(), String.t()}]

  @doc """
  Runs the export query of the application at `address`, `https://<host>` with no trailing slash,
  with `pairs` and `credential`, and answers the application's status and its body, not read. A
  refusal of more than 2 MiB is answered by its status alone, with an empty JSON object.
  """
  @callback export(address :: String.t(), pairs(), credential :: String.t()) ::
              {:ok, pos_integer(), binary()} | {:error, :unavailable | :too_large}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Ei.ApplicationsImpl do
  @moduledoc "`Ehos.Ei.Applications` over HTTPS with `Req`, on the pool `Ehos.Ei.applications_pool/1` starts."

  @behaviour Ehos.Ei.Applications

  @timeout 15_000
  # An answer sent a little at a time is still read for no longer than this.
  @deadline 30_000
  @max_body 2 * 1_048_576

  # D-229: every pod reaches the ingress controller as one address, which it holds to 64
  # connections, so a call keeps no connection open: a pod holds at most its 8 calls' connections.
  @impl true
  def export(address, pairs, credential), do: export(address, pairs, credential, [])

  @doc """
  `export/3`, with `deadline_ms:`, a shorter time than the 30 seconds that an answer is read for.
  """
  @spec export(String.t(), Ehos.Ei.Applications.pairs(), String.t(), deadline_ms: pos_integer()) ::
          {:ok, pos_integer(), binary()} | {:error, :unavailable | :too_large}
  def export(address, pairs, credential, opts) do
    opts = Keyword.validate!(opts, deadline_ms: @deadline)

    options = [
      method: :get,
      url: address <> "/api/queries/ehos_export",
      params: pairs,
      headers: [{"connection", "close"}],
      auth: {:bearer, credential},
      receive_timeout: @timeout,
      # The whole call, its status line and headers included.
      request_timeout: min(opts[:deadline_ms], @deadline),
      finch: [name: Ehos.Ei.ApplicationsPool],
      redirect: false,
      retry: false,
      decode_body: false,
      into: &bounded/2
    ]

    case Req.request(options) do
      {:ok, %Req.Response{status: status, body: body}} -> read(status, body)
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
  defp read(status, :unread) when status in 200..299, do: {:error, :too_large}
  defp read(status, :unread), do: {:ok, status, "{}"}
  defp read(status, body), do: {:ok, status, body}
end
