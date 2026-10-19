defmodule EhosWeb.TLSCertificateTest do
  # D-117: the governance plane ends the console's TLS with the pair the chart mounts, and serves a
  # renewed pair without a restart. Each test runs a real HTTPS listener and asks it, as a browser
  # would, which certificate it serves for the console's name.
  use ExUnit.Case, async: true

  alias EhosWeb.TLSCertificate

  @moduletag :tmp_dir
  @moduletag :capture_log
  @moduletag evidence: "D-117"

  # A server's pair as cert-manager writes it, `tls.crt` and `tls.key`; returns the certificate,
  # to compare with what a handshake is served.
  defp write_pair(dir) do
    %{server_config: server} =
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

    der = Keyword.fetch!(server, :cert)
    {type, key} = Keyword.fetch!(server, :key)

    File.write!(
      Path.join(dir, "tls.crt"),
      :public_key.pem_encode([{:Certificate, der, :not_encrypted}])
    )

    File.write!(Path.join(dir, "tls.key"), :public_key.pem_encode([{type, key, :not_encrypted}]))
    der
  end

  defp listen(dir, opts \\ []) do
    keeper =
      start_supervised!({TLSCertificate, [directory: dir, name: nil] ++ opts}, id: make_ref())

    {:ok, server} =
      Bandit.start_link(
        plug: fn conn, _ -> Plug.Conn.send_resp(conn, 200, "ok") end,
        scheme: :https,
        ip: :loopback,
        port: 0,
        startup_log: false,
        thousand_island_options: [transport_options: TLSCertificate.ssl_options(dir, keeper)]
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{keeper: keeper, port: port}
  end

  # The certificate served for the console's name.
  defp served(port) do
    {:ok, socket} =
      :ssl.connect(~c"127.0.0.1", port,
        verify: :verify_none,
        server_name_indication: ~c"ehos.localhost"
      )

    {:ok, der} = :ssl.peercert(socket)
    :ssl.close(socket)
    der
  end

  test "serves the pair it was given, and a renewed one at the next handshake, without a restart",
       %{tmp_dir: dir} do
    first = write_pair(dir)
    %{keeper: keeper, port: port} = listen(dir)
    assert served(port) == first

    renewed = write_pair(dir)
    :ok = TLSCertificate.refresh(keeper)
    assert served(port) == renewed
  end

  test "finds a renewed pair by itself, when its files change", %{tmp_dir: dir} do
    write_pair(dir)
    %{port: port} = listen(dir, check_ms: 20)

    # A second later, so the files' modification times differ at a second's resolution.
    Process.sleep(1_100)
    renewed = write_pair(dir)
    Process.sleep(200)

    assert served(port) == renewed
  end

  test "keeps the last good pair when the files do not read", %{tmp_dir: dir} do
    first = write_pair(dir)
    %{keeper: keeper, port: port} = listen(dir)

    File.write!(Path.join(dir, "tls.key"), "not a key")
    :ok = TLSCertificate.refresh(keeper)

    assert served(port) == first
  end

  test "does not start without a pair, so the listener does not either", %{tmp_dir: dir} do
    assert_raise MatchError, fn -> TLSCertificate.ssl_options(dir) end
  end
end
