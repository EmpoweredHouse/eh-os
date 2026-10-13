defmodule Ehos.Telemetry.Store do
  @moduledoc """
  The log store, VictoriaLogs, as the governance plane reads it (D-94, #464). Nothing else in EHOS
  names its address or its paths.

  Every request is narrowed twice, by the store and not by the query's text: to a tenant, by the
  `AccountID` and `ProjectID` headers, and to a scope, by `extra_stream_filters`, which the store
  applies to every subquery. Both come from the scope a caller checked, never from what a person
  sent. Nobody writes to the store's default tenant, `0:0`, so a request without them finds
  nothing.

  A reply is bounded: the store is given a few seconds, at most 4 MiB of lines is read, and every
  field of a line is cut at 16 KiB. A reply cut short says so, so the reader can go on from its
  last line.
  """

  require Logger

  alias Ehos.Telemetry.Query

  # D-94: applications in one tenant, EHOS's own workloads in another; ProjectID 0 in both.
  @tenants %{applications: "1", platform: "2"}

  @connect_timeout 2_000
  @receive_timeout 10_000
  @max_bytes 4 * 1024 * 1024
  @max_field_bytes 16 * 1024

  @typedoc "Whose lines: the applications' or EHOS's own."
  @type tenant :: :applications | :platform

  @typedoc "The stream fields a request is narrowed to, each with its one value."
  @type stream :: %{String.t() => String.t()}

  @doc "Whether the installation has a store this governance plane reads."
  @spec configured?() :: boolean()
  def configured?, do: config()[:url] != nil

  @doc """
  The request that asks the store for `logsql` within `tenant` and `stream`, before it is sent: its
  headers and its form, for a test to read. `:tail` asks for the lines as they come, from
  `start_offset` seconds back, with no end and no wait bound (D-97).
  """
  @spec request(tenant(), stream(), String.t(), :query | {:tail, non_neg_integer()}) ::
          Req.Request.t()
  def request(tenant, stream, logsql, kind \\ :query)
      when is_map_key(@tenants, tenant) and is_map(stream) and map_size(stream) > 0 and
             is_binary(logsql) do
    config = config()
    form = [query: logsql, extra_stream_filters: stream_filter(stream)]

    {path, form, receive_timeout} =
      case kind do
        :query -> {"query", form, @receive_timeout}
        {:tail, offset} -> {"tail", form ++ [start_offset: "#{offset}s"], :infinity}
      end

    Req.new(
      [
        method: :post,
        url: "#{config[:url]}/select/logsql/#{path}",
        headers: [{"accountid", @tenants[tenant]}, {"projectid", "0"}],
        form: form,
        connect_options: [timeout: @connect_timeout],
        receive_timeout: receive_timeout,
        retry: false,
        decode_body: false
      ] ++ Keyword.get(config, :req_options, [])
    )
  end

  @doc """
  Starts following `logsql` within `tenant` and `stream`: the store's reply comes to the calling
  process as messages, which `Req.parse_message/2` reads with the response returned.
  """
  @spec tail(tenant(), stream(), String.t(), non_neg_integer()) ::
          {:ok, Req.Response.t()} | {:error, :unavailable}
  def tail(tenant, stream, logsql, start_offset) do
    if configured?() do
      request = authorized(request(tenant, stream, logsql, {:tail, start_offset}))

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

  @doc """
  The lines the store holds for `logsql` within `tenant` and `stream`, newest first, each a map of
  its fields without the store's own stream fields, and whether the reply was read whole or `:cut`
  at the bound; `:unavailable` when there is no store, or it does not answer, or answers anything
  but lines; `:invalid` when it refuses the query.
  """
  @spec query(tenant(), stream(), String.t()) ::
          {:ok, [map()], :whole | :cut} | {:error, :unavailable | {:invalid, [String.t()]}}
  def query(tenant, stream, logsql) do
    if configured?() do
      tenant |> request(stream, logsql) |> send_request()
    else
      {:error, :unavailable}
    end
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
    for json <- String.split(body, "\n", trim: true), line = line(json), do: line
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

  # The path is the chart's (EHOS_TELEMETRY_STORE_PASSWORD_FILE), set when the server starts and
  # never from a request, so Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  defp credentials do
    password = config() |> Keyword.fetch!(:password_file) |> File.read!() |> String.trim()
    Base.encode64("ehos:" <> password)
  end

  defp config, do: Application.get_env(:ehos, Ehos.Telemetry, [])
end
