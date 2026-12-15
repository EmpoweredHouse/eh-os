defmodule Ehos.Operator.CollectorMetricsTest do
  # D-238: the operator reads a log collector's metrics from its pod, bounded in time and size.
  use ExUnit.Case, async: true

  alias Ehos.Operator.CollectorMetricsImpl

  test "reads the metrics the collector serves on its pod's address" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.host == "10.0.0.1"
      assert conn.port == 8888
      assert conn.request_path == "/metrics"
      Plug.Conn.send_resp(conn, 200, "otelcol_process_uptime_seconds_total 3\n")
    end)

    assert CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__}) ==
             {:ok, "otelcol_process_uptime_seconds_total 3\n"}
  end

  test "puts an IPv6 address in brackets" do
    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.host == "fd00::1"
      Plug.Conn.send_resp(conn, 200, "")
    end)

    assert {:ok, ""} = CollectorMetricsImpl.read("fd00::1", plug: {Req.Test, __MODULE__})
  end

  test "says what a collector answered when it is not the metrics" do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 503, "starting"))

    assert CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__}) ==
             {:error, "it answered 503"}
  end

  test "refuses metrics larger than 1 MiB" do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 200, String.duplicate("x", 1_048_577)))

    assert CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__}) ==
             {:error, "its metrics are larger than 1 MiB"}
  end

  test "refuses metrics larger than 1 MiB that arrive in many small parts" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)

      Enum.reduce_while(1..1_100, conn, fn _part, conn ->
        case Plug.Conn.chunk(conn, String.duplicate("x", 1024)) do
          {:ok, conn} -> {:cont, conn}
          {:error, :closed} -> {:halt, conn}
        end
      end)
    end)

    assert CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__}) ==
             {:error, "its metrics are larger than 1 MiB"}
  end

  test "gives up on a collector that takes longer than its bound to answer" do
    Req.Test.stub(__MODULE__, fn conn ->
      Process.sleep(1_000)
      Plug.Conn.send_resp(conn, 200, "late")
    end)

    assert CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__}, timeout: 50) ==
             {:error, "it did not answer within 50 ms"}
  end

  test "says why when the collector does not answer" do
    Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :econnrefused))

    assert {:error, message} =
             CollectorMetricsImpl.read("10.0.0.1", plug: {Req.Test, __MODULE__})

    assert message =~ "connection refused"
  end
end
