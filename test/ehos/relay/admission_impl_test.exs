defmodule Ehos.Relay.AdmissionImplTest do
  # An instance of its own on the loopback that speaks as much of PostgreSQL's protocol as the
  # check reads: TLS after the request for it, then one answer to the startup message.
  use ExUnit.Case, async: true

  alias Ehos.Relay.{AdmissionImpl, Settings}

  @moduletag evidence: "D-194"

  # PostgreSQL's request for a SCRAM-SHA-256 password, and its refusal by pg_hba.
  @asks_password <<?R, 23::32, 10::32, "SCRAM-SHA-256", 0, 0>>
  @refused_body <<"SFATAL", 0, "C28000", 0, "Mpg_hba.conf rejects connection", 0, 0>>
  @refused <<?E, byte_size(@refused_body) + 4::32, @refused_body::binary>>
  @too_many_body <<"SFATAL", 0, "C53300", 0, "Msorry, too many clients already", 0, 0>>
  @too_many <<?E, byte_size(@too_many_body) + 4::32, @too_many_body::binary>>

  test "counts an instance that answers with pg_hba's refusal, and asks a session's role's sign-in" do
    test = self()

    refusing =
      instance(fn startup ->
        send(test, {:startup, startup})
        @refused
      end)

    admitting = instance(fn _startup -> @asks_password end)

    assert AdmissionImpl.refusing(settings(["localhost"], refusing)) == ["localhost"]
    assert AdmissionImpl.refusing(settings(["localhost"], admitting)) == []

    assert_received {:startup, <<_length::32, 196_608::32, parameters::binary>>}
    assert parameters =~ <<"user", 0, "ehos_s_00000000000000000000", 0, "database", 0, "apps", 0>>
  end

  test "does not count an instance that refuses otherwise, does not answer or speaks no TLS" do
    too_many = instance(fn _startup -> @too_many end)
    assert AdmissionImpl.refusing(settings(["localhost"], too_many)) == []

    assert AdmissionImpl.refusing(settings(["localhost"], closed_port())) == []

    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, no_tls} = :inet.port(listen)

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(listen)
      {:ok, _request} = :gen_tcp.recv(socket, 8)
      :ok = :gen_tcp.send(socket, "N")
      Process.sleep(1_000)
    end)

    assert AdmissionImpl.refusing(settings(["localhost"], no_tls)) == []
  end

  test "asks every instance at once, so instances that stall do not add up" do
    stalls = stalling_instance()
    started = System.monotonic_time(:millisecond)

    assert AdmissionImpl.refusing(settings(["localhost", "127.0.0.1"], stalls)) == []
    # Each stalls for its TLS handshake's 2 s after the request for TLS, so one after the other
    # they take 4 s at the least; at once, about 2 s, and more on a loaded machine.
    assert System.monotonic_time(:millisecond) - started < 4_000
  end

  defp settings(instances, port),
    do: %Settings{
      instances: instances,
      instance_port: port,
      port: 5433,
      health_port: 4001,
      max_connections: 10
    }

  # Accepts one connection, takes TLS, reads the startup message and answers it with `answer`.
  defp instance(answer) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    certificate = certificate()

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(listen)
      {:ok, <<8::32, 80_877_103::32>>} = :gen_tcp.recv(socket, 8)
      :ok = :gen_tcp.send(socket, "S")
      {:ok, tls} = :ssl.handshake(socket, certificate, 5_000)
      {:ok, <<length::32>>} = :ssl.recv(tls, 4)
      {:ok, rest} = :ssl.recv(tls, length - 4)
      :ok = :ssl.send(tls, answer.(<<length::32, rest::binary>>))
      Process.sleep(1_000)
    end)

    port
  end

  # Takes every connection's request for TLS, says yes, and never starts it.
  defp stalling_instance do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    accept = fn accept -> stall(listen, accept) end
    spawn_link(fn -> accept.(accept) end)
    port
  end

  defp stall(listen, accept) do
    {:ok, socket} = :gen_tcp.accept(listen)
    {:ok, _request} = :gen_tcp.recv(socket, 8)
    :ok = :gen_tcp.send(socket, "S")
    accept.(accept)
  end

  defp certificate do
    data =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [key: {:namedCurve, :secp256r1}, digest: :sha256]
        },
        client_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [key: {:namedCurve, :secp256r1}, digest: :sha256]
        }
      })

    data[:server_config]
  end

  defp closed_port do
    {:ok, listen} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listen)
    :ok = :gen_tcp.close(listen)
    port
  end
end
