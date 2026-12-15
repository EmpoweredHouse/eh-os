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
  bounded: two seconds to connect, five to answer, no retry, no redirect, and at most 1 MiB read.

  `read/2` takes, for its own test, Req.Test's `plug:`, and nothing that lifts a bound.
  """

  @behaviour Ehos.Operator.CollectorMetrics

  # The port deploy/charts/ehos/files/telemetry/collector.yaml serves the metrics on (D-234).
  @port 8888
  @connect_timeout 2_000
  @receive_timeout 5_000
  @max_bytes 1024 * 1024

  @doc "Reads, as `c:Ehos.Operator.CollectorMetrics.read/1` does; `opts` take `plug:`, for a test."
  @impl true
  @spec read(String.t(), keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def read(address, opts \\ []) do
    opts = Keyword.validate!(opts, [:plug])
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

    case Req.request(request) do
      {:ok, %Req.Response{body: :too_large}} -> {:error, "its metrics are larger than 1 MiB"}
      {:ok, %Req.Response{status: 200, body: body}} -> {:ok, IO.iodata_to_binary(body)}
      {:ok, %Req.Response{status: status}} -> {:error, "it answered #{status}"}
      {:error, exception} -> {:error, Exception.message(exception)}
    end
  end

  # An IPv6 address goes in brackets in a URL.
  defp host(address), do: if(String.contains?(address, ":"), do: "[#{address}]", else: address)

  # Keeps at most @max_bytes of the body, and stops reading past it.
  defp bounded({:data, data}, {request, response}) do
    body = [response.body || [], data]

    if IO.iodata_length(body) > @max_bytes do
      {:halt, {request, %{response | body: :too_large}}}
    else
      {:cont, {request, %{response | body: body}}}
    end
  end
end
