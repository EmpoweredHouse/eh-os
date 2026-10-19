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

  # A keeper of the test's own, under a key no other test shares.
  defp keeper(dir, opts \\ []) do
    key = make_ref()

    pid =
      start_supervised!({TLSCertificate, [directory: dir, name: nil, key: key] ++ opts}, id: key)

    {pid, key}
  end

  defp listen(dir, opts \\ []) do
    {keeper, key} = keeper(dir, opts)

    {:ok, server} =
      Bandit.start_link(
        plug: fn conn, _ -> Plug.Conn.send_resp(conn, 200, "ok") end,
        scheme: :https,
        ip: :loopback,
        port: 0,
        startup_log: false,
        thousand_island_options: [transport_options: TLSCertificate.ssl_options(dir, key)]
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

  test "does not start without a pair, so EHOS does not either", %{tmp_dir: dir} do
    assert {:error, "the console's certificate in " <> _} = TLSCertificate.check(dir)

    assert {:error, _reason} =
             start_supervised({TLSCertificate, directory: dir, name: nil, key: make_ref()})
  end

  # A certificate of one renewal and the key of another, as a read across the kubelet's swap
  # would find them.
  test "refuses a key that is not its certificate's, and keeps the last good pair", %{
    tmp_dir: dir
  } do
    first = write_pair(dir)
    %{keeper: keeper, port: port} = listen(dir)
    other = Path.join(dir, "other")
    File.mkdir_p!(other)
    write_pair(other)
    File.cp!(Path.join(other, "tls.key"), Path.join(dir, "tls.key"))

    assert {:error, "the console's certificate in " <> message} = TLSCertificate.check(dir)
    assert message =~ "key_is_not_the_certificates"

    :ok = TLSCertificate.refresh(keeper)
    assert served(port) == first
  end

  test "serves the last good pair while its keeper restarts", %{tmp_dir: dir} do
    first = write_pair(dir)
    %{keeper: keeper, port: port} = listen(dir)

    Process.exit(keeper, :kill)
    assert served(port) == first
  end

  describe "the listener the endpoint is given" do
    # The plain listener's options as config/config.exs gives them.
    @http [
      thousand_island_options: [shutdown_timeout: 15_000],
      websocket_options: [max_fragmented_message_size: 262_144],
      http_2_options: [enabled: false]
    ]

    defp start_listener(dir) do
      write_pair(dir)
      {_keeper, key} = keeper(dir)
      options = TLSCertificate.listener_options(@http, dir, 0, key)

      {:ok, server} =
        Bandit.start_link(
          [
            plug: fn conn, _ -> Plug.Conn.send_resp(conn, 200, "ok") end,
            scheme: :https,
            startup_log: false
          ] ++ Keyword.drop(options, [:ip])
        )

      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
      port
    end

    test "carries the plain listener's options: HTTP/1.1 alone, whatever a client offers",
         %{tmp_dir: dir} do
      port = start_listener(dir)

      {:ok, socket} =
        :ssl.connect(~c"127.0.0.1", port,
          verify: :verify_none,
          server_name_indication: ~c"ehos.localhost",
          alpn_advertised_protocols: ["h2", "http/1.1"]
        )

      assert :ssl.negotiated_protocol(socket) == {:ok, "http/1.1"}
      :ssl.close(socket)

      assert Keyword.fetch!(TLSCertificate.listener_options(@http, dir, 4443), :websocket_options) ==
               [max_fragmented_message_size: 262_144]
    end

    test "closes a connection that does not finish its handshake", %{tmp_dir: dir} do
      port = start_listener(dir)
      {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

      # It sends nothing; the listener gives up within the bound config/test.exs sets.
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 10_000)
    end

    test "refuses a client's renegotiation", %{tmp_dir: dir} do
      port = start_listener(dir)

      {:ok, socket} =
        :ssl.connect(~c"127.0.0.1", port,
          verify: :verify_none,
          server_name_indication: ~c"ehos.localhost",
          versions: [:"tlsv1.2"]
        )

      assert {:error, _refused} = :ssl.renegotiate(socket)
    end

    test "names the key's file, never the key, among the listener's options", %{tmp_dir: dir} do
      write_pair(dir)
      [{_type, der, _}] = dir |> Path.join("tls.key") |> File.read!() |> :public_key.pem_decode()
      options = TLSCertificate.listener_options(@http, dir, 4443)

      refute :erlang.term_to_binary(options) =~ der

      assert [%{keyfile: keyfile}] =
               options[:thousand_island_options][:transport_options][:certs_keys]

      assert keyfile == Path.join(dir, "tls.key")
    end
  end
end
