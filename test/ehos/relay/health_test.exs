defmodule Ehos.Relay.HealthTest do
  use ExUnit.Case, async: true

  import Hammox
  import Plug.Test

  alias Ehos.Relay.{AdmissionMock, Health, Settings}

  @moduletag evidence: "D-194"

  setup :verify_on_exit!

  @settings %Settings{
    instances: ["shared-rw.ehos-data.svc", "trial-rw.ehos-data.svc"],
    port: 5433,
    health_port: 4001,
    instance_port: 5432,
    max_connections: 1_000
  }

  test "is admitted once no instance refuses the pod" do
    mock_refusing([])

    conn = call(:get, "/health/admitted")
    assert {conn.status, conn.resp_body} == {200, "ok"}
  end

  test "is not admitted while an instance refuses the pod" do
    mock_refusing(["trial-rw.ehos-data.svc"])

    conn = call(:get, "/health/admitted")
    assert {conn.status, conn.resp_body} == {503, "not admitted yet"}
  end

  test "is live without asking the instances, and knows no other path" do
    assert call(:get, "/health/live").status == 200
    assert call(:get, "/health/ready").status == 404
  end

  defp call(method, path),
    do: method |> conn(path) |> Health.call(Health.init(settings: @settings))

  defp mock_refusing(hosts),
    do: expect(AdmissionMock, :refusing, fn @settings -> hosts end)
end
