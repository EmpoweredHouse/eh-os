defmodule Ehos.Operator.CollectorMetrics do
  @moduledoc """
  Reads a log collector's own metrics, in Prometheus' text format, from its pod (D-234), for
  `Ehos.Operator.CollectorLosses`.

  A behaviour so its caller can be tested without a collector (`Ehos.Operator.CollectorMetricsMock`,
  D-160); the implementation is `Ehos.Operator.CollectorMetricsImpl`, chosen at compile time with
  `config :ehos, Ehos.Operator.CollectorMetrics, impl: …`.
  """

  @doc """
  The metrics the collector at `address`, its pod's IP address, serves, as text; an error when it
  does not answer in time, or answers anything but 200.
  """
  @callback read(address :: String.t()) :: {:ok, String.t()} | {:error, String.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Operator.CollectorMetricsImpl do
  @moduledoc """
  Reads a collector's metrics over HTTP, on the port the chart serves them on. A request is
  bounded: two seconds to connect, five for each wait for data, ten for the whole answer, no retry,
  no redirect, and at most 1 MiB read.

  `read/2` takes, for its own test, Req.Test's `plug:` and a shorter bound on the whole answer, and
  nothing that lifts a bound.
  """

  @behaviour Ehos.Operator.CollectorMetrics

  # The port deploy/charts/ehos/files/telemetry/collector.yaml serves the metrics on (D-234).
  @port 8888
  @connect_timeout 2_000
  @receive_timeout 5_000
  # The whole answer: `receive_timeout` bounds each wait for data, not a collector that sends a byte
  # before each wait ends.
  @read_timeout 10_000
  @max_bytes 1024 * 1024

  @doc """
  Reads, as `c:Ehos.Operator.CollectorMetrics.read/1` does. `opts`, for a test: `plug:`, and
  `timeout:`, milliseconds for the whole answer, which only shortens its bound.
  """
  @impl true
  @spec read(String.t(), keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def read(address, opts \\ []) do
    opts = Keyword.validate!(opts, [:plug, timeout: @read_timeout])
    timeout = min(opts[:timeout], @read_timeout)
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    request =
      Req.new(
        plug ++
          [
            url: "http://#{host(address)}:#{@port}/metrics",
            connect_options: [timeout: @connect_timeout],
            receive_timeout: @receive_timeout,
            retry: false,
            redirect: false,
            decode_body: false,
            into: &bounded/2
          ]
      )

    task = Task.async(fn -> Req.request(request) end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      nil -> {:error, "it did not answer within #{timeout} ms"}
      {:ok, result} -> answer(result)
    end
  end

  defp answer(result) do
    case result do
      {:ok, %Req.Response{body: :too_large}} -> {:error, "its metrics are larger than 1 MiB"}
      {:ok, %Req.Response{status: 200, body: body}} -> {:ok, IO.iodata_to_binary(body)}
      {:ok, %Req.Response{status: status}} -> {:error, "it answered #{status}"}
      {:error, exception} -> {:error, Exception.message(exception)}
    end
  end

  # An IPv6 address goes in brackets in a URL.
  defp host(address), do: if(String.contains?(address, ":"), do: "[#{address}]", else: address)

  # Keeps at most @max_bytes of the body, and stops reading past it. The size so far is kept beside
  # the body, so each chunk costs its own length, not the body's.
  defp bounded({:data, data}, {request, response}) do
    size = Req.Response.get_private(response, :size, 0) + byte_size(data)

    if size > @max_bytes do
      {:halt, {request, %{response | body: :too_large}}}
    else
      response = Req.Response.put_private(response, :size, size)
      {:cont, {request, %{response | body: [response.body || [], data]}}}
    end
  end
end
