defmodule EhosWeb.HealthTest do
  use ExUnit.Case, async: true

  import Hammox
  import Plug.Test

  setup :verify_on_exit!

  defp call(path), do: EhosWeb.Health.call(conn(:get, path), EhosWeb.Health.init([]))

  test "live answers 200 without asking anything" do
    conn = call("/health/live")

    assert conn.status == 200
  end

  test "ready answers 200 when the node is ready" do
    expect(Ehos.HealthMock, :ready, fn -> :ok end)

    assert call("/health/ready").status == 200
  end

  test "ready answers 503 with the reason when the node is not ready" do
    expect(Ehos.HealthMock, :ready, fn -> {:error, "database: connection refused"} end)

    conn = call("/health/ready")

    assert conn.status == 503
    assert conn.resp_body == "database: connection refused"
  end

  test "anything else is not found" do
    assert call("/").status == 404
    assert call("/metrics").status == 404
  end
end
