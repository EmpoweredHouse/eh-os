defmodule Ehos.Telemetry.Store do
  @moduledoc """
  Reads the log store, VictoriaLogs, for the governance plane (D-94). Nothing else in EHOS
  names its address or its paths.

  Every request is narrowed twice, by the store and not by the query's text: to a tenant, by the
  `AccountID` and `ProjectID` headers, and to a scope, by `extra_stream_filters`, which the store
  applies to every subquery. Both come from the scope a caller checked, never from what a person
  sent. Nobody writes to the store's default tenant, `0:0`, so a request without them finds
  nothing.

  The address is the stores' proxy (D-232). It sends the applications' tenant to their store,
  EHOS's own to a store of its own, which the applications' lines never reach (D-233), and the
  security tenant to a third (D-244), and refuses any other tenant: a reading names its tenant,
  never a store.

  A reply is bounded: the store is given a few seconds, at most 4 MiB of lines is read, and every
  field of a line is cut at 16 KiB. A reply cut short says so, so the reader can go on from its
  last line.

  A behaviour, so the tests of what reads the logs say what the store answers
  (`Ehos.Telemetry.StoreMock`, D-160). The implementation is `Ehos.Telemetry.StoreImpl`, chosen at
  compile time with `config :ehos, Ehos.Telemetry.Store, impl: …`; the store's address and
  password are what `Ehos.Telemetry.Settings` answers.
  """

  alias Ehos.Telemetry.{Query, Settings}

  # D-94: applications in one tenant, EHOS's own workloads in another; D-244: the security lines,
  # the ingress controller's access log, the cluster's own components and the server's own lines
  # (D-245), in a third. ProjectID 0 in each.
  @tenants %{applications: "1", platform: "2", security: "3"}

  @max_field_bytes 16 * 1024

  @typedoc "Whose lines: the applications', EHOS's own or the security lines."
  @type tenant :: :applications | :platform | :security

  @typedoc "The stream fields a request is narrowed to, each with its one value."
  @type stream :: %{String.t() => String.t()}

  @typedoc """
  A tail the store opened with `c:tail/4`. Only the store reads its messages, with
  `c:read_tail/2`, and cancels it, with `c:cancel_tail/1`; a caller holds it and looks no further.
  """
  # Not @opaque: the implementation, a module of its own, builds it and hands it to Req, which an
  # opaque type allows only in this module.
  @type tail :: Req.Response.t()

  @typedoc """
  A part of a tail's reply: data as it comes, which need not end where a line does, `:done` when
  the store ends the reply, or another part, which carries no line.
  """
  @type tail_part :: {:data, binary()} | :done | {atom(), term()}

  @doc """
  The lines the store holds for `logsql` within `tenant` and `stream`, newest first, each a map of
  its fields without the store's own stream fields, and whether the reply was read whole or `:cut`
  at the bound; `:unavailable` when there is no store, or it does not answer, or answers anything
  but lines; `:invalid` when it refuses the query.
  """
  @callback query(tenant(), stream(), String.t()) ::
              {:ok, [map()], :whole | :cut} | {:error, :unavailable | {:invalid, [String.t()]}}

  @doc """
  Starts following `logsql` within `tenant` and `stream`, from `start_offset` seconds back, with no
  end and no wait bound (D-97): the store's reply comes to the calling process as messages, which
  `c:read_tail/2` reads with the tail returned.
  """
  @callback tail(tenant(), stream(), String.t(), non_neg_integer()) ::
              {:ok, tail()} | {:error, :unavailable}

  @doc """
  Reads `message`, which the calling process received, as a message of `tail`: its parts in order,
  an error when the store's connection failed, or `:unknown` when the message is not the tail's.
  Called in the process that opened the tail.
  """
  @callback read_tail(tail(), message :: term()) ::
              {:ok, [tail_part()]} | {:error, Exception.t()} | :unknown

  @doc """
  Cancels `tail`: the store's connection is closed, and the tail's messages already in the calling
  process's mailbox are dropped. Called in the process that opened the tail.
  """
  @callback cancel_tail(tail()) :: :ok

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc "Whether the installation has a store this governance plane reads."
  @spec configured?() :: boolean()
  def configured?, do: Settings.current().store() != nil

  @doc "The store's `AccountID` of `tenant` (D-94)."
  @spec account_id(tenant()) :: String.t()
  def account_id(tenant) when is_map_key(@tenants, tenant), do: Map.fetch!(@tenants, tenant)

  @doc """
  A line of the store's reply, one JSON object, as a reading returns it: without the store's own
  stream fields, each field cut at 16 KiB. `nil` when it is not one.
  """
  @spec line(binary()) :: map() | nil
  def line(json) do
    case Jason.decode(json) do
      {:ok, %{} = fields} ->
        fields
        |> Map.drop(["_stream", "_stream_id"])
        |> Map.new(fn {key, value} -> {key, cut(value)} end)

      _other ->
        nil
    end
  end

  @doc """
  `{field="value",…}`: the stream filter for `stream`, each value quoted so that none ends it.
  """
  @spec stream_filter(stream()) :: String.t()
  def stream_filter(stream) do
    fields =
      stream
      |> Enum.sort()
      |> Enum.map_join(",", fn {field, value} -> "#{field}=#{Query.quote_text(value)}" end)

    "{#{fields}}"
  end

  defp cut(value) when is_binary(value) and byte_size(value) > @max_field_bytes,
    do: value |> binary_part(0, @max_field_bytes) |> valid_prefix()

  defp cut(value), do: value

  # A cut in the middle of a character drops the rest of it: at most three bytes, since what
  # Jason decoded is valid UTF-8.
  defp valid_prefix(binary, tries \\ 3) do
    if String.valid?(binary) or tries == 0,
      do: binary,
      else: valid_prefix(binary_part(binary, 0, byte_size(binary) - 1), tries - 1)
  end
end

defmodule Ehos.Telemetry.StoreImpl do
  @moduledoc """
  VictoriaLogs over HTTP, at the address and with the password file `Ehos.Telemetry.Settings`
  names. A request is bounded: two seconds to connect, ten to answer a reading, no retry, no
  redirect, and at most 4 MiB of a reading's lines read.

  `query/4` and `tail/5` take, for their own test, Req.Test's `plug:`, and nothing that lifts a
  bound.
  """

  @behaviour Ehos.Telemetry.Store

  require Logger

  alias Ehos.Telemetry.{Settings, Store}

  @connect_timeout 2_000
  @receive_timeout 10_000
  @max_bytes 4 * 1024 * 1024

  @doc "Reads, as `c:Ehos.Telemetry.Store.query/3` does; `opts` take `plug:`, for a test."
  @impl true
  @spec query(Store.tenant(), Store.stream(), String.t(), keyword()) ::
          {:ok, [map()], :whole | :cut} | {:error, :unavailable | {:invalid, [String.t()]}}
  def query(tenant, stream, logsql, opts \\ []) do
    opts = Keyword.validate!(opts, [:plug])

    if Store.configured?() do
      tenant |> request(stream, logsql, :query, opts) |> send_request()
    else
      {:error, :unavailable}
    end
  end

  @doc "Follows, as `c:Ehos.Telemetry.Store.tail/4` does; `opts` take `plug:`, for a test."
  @impl true
  @spec tail(Store.tenant(), Store.stream(), String.t(), non_neg_integer(), keyword()) ::
          {:ok, Store.tail()} | {:error, :unavailable}
  def tail(tenant, stream, logsql, start_offset, opts \\ []) do
    opts = Keyword.validate!(opts, [:plug])

    if Store.configured?() do
      request = authorized(request(tenant, stream, logsql, {:tail, start_offset}, opts))

      case Req.request(request, into: :self) do
        {:ok, %Req.Response{status: 200} = response} ->
          {:ok, response}

        {:ok, %Req.Response{status: status} = response} ->
          _ = Req.cancel_async_response(response)
          Logger.warning("the log store answered #{status} to a tail")
          {:error, :unavailable}

        {:error, exception} ->
          Logger.warning("the log store did not answer: #{Exception.message(exception)}")
          {:error, :unavailable}
      end
    else
      {:error, :unavailable}
    end
  rescue
    exception in File.Error ->
      Logger.warning(
        "the log store's password could not be read: #{Exception.message(exception)}"
      )

      {:error, :unavailable}
  end

  @doc "Reads a message of a tail, as `c:Ehos.Telemetry.Store.read_tail/2` does."
  @impl true
  @spec read_tail(Store.tail(), term()) ::
          {:ok, [Store.tail_part()]} | {:error, Exception.t()} | :unknown
  def read_tail(tail, message), do: Req.parse_message(tail, message)

  @doc "Cancels a tail, as `c:Ehos.Telemetry.Store.cancel_tail/1` does."
  @impl true
  @spec cancel_tail(Store.tail()) :: :ok
  def cancel_tail(tail), do: Req.cancel_async_response(tail)

  # The request that asks the store for `logsql` within `tenant` and `stream`. `:tail` asks for
  # the lines as they come, from `start_offset` seconds back, with no end and no wait bound
  # (D-97). A test's plug first, the bounds after it, so none is lifted.
  defp request(tenant, stream, logsql, kind, opts)
       when is_map(stream) and map_size(stream) > 0 and is_binary(logsql) do
    form = [query: logsql, extra_stream_filters: Store.stream_filter(stream)]
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    {path, form, receive_timeout} =
      case kind do
        :query -> {"query", form, @receive_timeout}
        {:tail, offset} -> {"tail", form ++ [start_offset: "#{offset}s"], :infinity}
      end

    Req.new(
      plug ++
        [
          method: :post,
          url: "#{store().url}/select/logsql/#{path}",
          headers: [{"accountid", Store.account_id(tenant)}, {"projectid", "0"}],
          form: form,
          connect_options: [timeout: @connect_timeout],
          receive_timeout: receive_timeout,
          retry: false,
          # A redirect would send the query and the tenant to another host (#1458).
          redirect: false,
          decode_body: false
        ]
    )
  end

  defp authorized(request),
    do: Req.Request.put_header(request, "authorization", "Basic " <> credentials())

  defp send_request(request) do
    request = authorized(request)

    case Req.request(request, into: &collect/2) do
      {:ok, %Req.Response{status: 200} = response} ->
        {body, read} = body(response)
        {:ok, lines(body), read}

      # LogsQL the store cannot run, a time it does not take among them: no retry helps.
      {:ok, %Req.Response{status: 400}} ->
        Logger.warning("the log store refused a query")
        {:error, {:invalid, ["the log store does not take this query"]}}

      {:ok, %Req.Response{status: status}} ->
        Logger.warning("the log store answered #{status}")
        {:error, :unavailable}

      {:error, exception} ->
        Logger.warning("the log store did not answer: #{Exception.message(exception)}")
        {:error, :unavailable}
    end
  rescue
    exception in File.Error ->
      Logger.warning(
        "the log store's password could not be read: #{Exception.message(exception)}"
      )

      {:error, :unavailable}
  end

  # The body as it comes, until it passes the bound: the lines read by then are kept, and the
  # request is stopped.
  defp collect({:data, data}, {request, response}) do
    {kept, size} = Req.Response.get_private(response, :ehos_body, {[], 0})
    size = size + byte_size(data)
    response = Req.Response.put_private(response, :ehos_body, {[data | kept], size})

    if size > @max_bytes,
      do: {:halt, {request, Req.Response.put_private(response, :ehos_cut, true)}},
      else: {:cont, {request, response}}
  end

  defp body(response) do
    {kept, _size} = Req.Response.get_private(response, :ehos_body, {[], 0})
    read = if Req.Response.get_private(response, :ehos_cut), do: :cut, else: :whole
    {kept |> Enum.reverse() |> IO.iodata_to_binary(), read}
  end

  # One JSON object a line. A line the bound cut short, the last, is not JSON, and is dropped.
  defp lines(body) do
    for json <- String.split(body, "\n", trim: true), line = Store.line(json), do: line
  end

  # The path is the chart's (EHOS_TELEMETRY_STORE_PASSWORD_FILE), set when the server starts and
  # never from a request, so Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  defp credentials do
    password = store().password_file |> File.read!() |> String.trim()
    # D-232: the store's proxy knows the governance plane by this name, and lets it only select.
    Base.encode64("governance:" <> password)
  end

  defp store, do: Settings.current().store()
end
