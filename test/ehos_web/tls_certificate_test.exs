defmodule EhosWeb.TLSCertificateTest do
  # D-117: the governance plane ends the console's TLS with the pair the chart mounts, and serves a
  # renewed pair without a restart. Each test runs a real HTTPS listener and asks it, as a browser
  # would, which certificate it serves for the console's name.
  use ExUnit.Case, async: true

  alias Ehos.Alerts.Refusals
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

  # What the listener serves once it serves `expected`, or after 10 seconds: a busy machine makes the
  # periodic check late.
  defp served_soon(port, expected, attempts \\ 200) do
    served = served(port)

    if served == expected or attempts == 0 do
      served
    else
      Process.sleep(50)
      served_soon(port, expected, attempts - 1)
    end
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

    renewed = write_pair(dir)

    # As written a minute later: the files' modification times are read to the second.
    later = System.os_time(:second) + 60
    for file <- ["tls.crt", "tls.key"], do: File.touch!(Path.join(dir, file), later)

    assert served_soon(port, renewed) == renewed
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

    # It answers with the client's address as the request saw it.
    defp start_listener(dir) do
      write_pair(dir)
      {_keeper, key} = keeper(dir)
      options = TLSCertificate.listener_options(@http, dir, 0, key)

      {:ok, server} =
        Bandit.start_link(
          [
            plug: fn conn, _ ->
              Plug.Conn.send_resp(conn, 200, :inet.ntoa(conn.remote_ip) |> to_string())
            end,
            scheme: :https,
            startup_log: false
          ] ++ Keyword.drop(options, [:ip])
        )

      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
      port
    end

    @signature <<13, 10, 13, 10, 0, 13, 10, 81, 85, 73, 84, 10>>

    # A PROXY protocol v2 header, as Traefik's ServersTransportTCP sends it, naming `client`; or a
    # LOCAL one, naming none.
    defp proxy_header(:local), do: <<@signature, 0x20, 0x00, 0::16>>
    defp proxy_header(:unspecified), do: <<@signature, 0x21, 0x00, 0::16>>

    defp proxy_header({a, b, c, d}) do
      addresses = <<a, b, c, d, 127, 0, 0, 1, 40_000::16, 4443::16>>
      <<@signature, 0x21, 0x11, byte_size(addresses)::16, addresses::binary>>
    end

    defp proxy_header({_, _, _, _, _, _, _, _} = address) do
      source = for group <- Tuple.to_list(address), into: <<>>, do: <<group::16>>
      addresses = <<source::binary, 0::128, 40_000::16, 4443::16>>
      <<@signature, 0x21, 0x21, byte_size(addresses)::16, addresses::binary>>
    end

    # The address a request over a connection naming `client` is seen from.
    defp remote_ip(port, client) do
      {:ok, socket} = connect(port, client)

      :ok =
        :ssl.send(socket, "GET / HTTP/1.1\r\nhost: ehos.localhost\r\nconnection: close\r\n\r\n")

      {:ok, response} = recv_all(socket)
      response |> String.split("\r\n\r\n") |> List.last()
    end

    # A connection as it arrives from the ingress controller: the header, then TLS.
    defp connect(port, client, tls_options \\ []) do
      {:ok, tcp} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      :ok = :gen_tcp.send(tcp, proxy_header(client))

      :ssl.connect(
        tcp,
        [verify: :verify_none, server_name_indication: ~c"ehos.localhost"] ++ tls_options,
        10_000
      )
    end

    test "carries the plain listener's options: HTTP/1.1 alone, whatever a client offers",
         %{tmp_dir: dir} do
      port = start_listener(dir)

      {:ok, socket} =
        connect(port, {203, 0, 113, 7}, alpn_advertised_protocols: ["h2", "http/1.1"])

      assert :ssl.negotiated_protocol(socket) == {:ok, "http/1.1"}
      :ssl.close(socket)

      assert Keyword.fetch!(TLSCertificate.listener_options(@http, dir, 4443), :websocket_options) ==
               [max_fragmented_message_size: 262_144]
    end

    test "sees the client the ingress controller names, not the ingress controller", %{
      tmp_dir: dir
    } do
      port = start_listener(dir)

      assert remote_ip(port, {203, 0, 113, 7}) == "203.0.113.7"
      assert remote_ip(port, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 7}) == "2001:db8::7"
      # Traefik's own connections: the address they come from.
      assert remote_ip(port, :local) == "127.0.0.1"
      # A PROXY header with no addresses: the same, as the protocol says.
      assert remote_ip(port, :unspecified) == "127.0.0.1"
    end

    test "counts an IPv6 client by its /64", %{tmp_dir: dir} do
      port = start_listener(dir)

      for host <- 1..3, do: held(port, {0x2001, 0xDB8, 1, 2, 0, 0, 0, host})

      assert {:error, _closed} = connect(port, {0x2001, 0xDB8, 1, 2, 9, 9, 9, 9})
      assert {:ok, _other} = connect(port, {0x2001, 0xDB8, 1, 3, 0, 0, 0, 1})

      # An IPv4 address written as IPv6 is its own client, not one with every other such. One no
      # other test uses: every listener counts in one registry, which outlives a test's own.
      for last <- 1..3, do: held(port, {0, 0, 0, 0, 0, 0xFFFF, 0xC633, 0x64C8 + last})

      assert {:ok, _other} = connect(port, {0, 0, 0, 0, 0, 0xFFFF, 0xC633, 0x64D0})
    end

    test "closes a connection that sends no PROXY header", %{tmp_dir: dir} do
      port = start_listener(dir)

      assert {:error, _closed} =
               :ssl.connect(~c"127.0.0.1", port,
                 verify: :verify_none,
                 server_name_indication: ~c"ehos.localhost"
               )
    end

    test "closes a connection that sends nothing at all", %{tmp_dir: dir} do
      port = start_listener(dir)
      {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

      # Thousand Island asks for the peer before the handshake, and the header is waited for then,
      # within the same bound.
      assert :gen_tcp.recv(socket, 0, 20_000) == {:error, :closed}
    end

    test "closes a connection that does not finish its handshake", %{tmp_dir: dir} do
      port = start_listener(dir)
      {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
      :ok = :gen_tcp.send(socket, proxy_header({203, 0, 113, 7}))

      # The header, then nothing; the listener gives up within the bound config/test.exs sets.
      assert :gen_tcp.recv(socket, 0, 20_000) == {:error, :closed}
    end

    # config/test.exs allows three per client.
    test "lets one client hold only so many connections, and another its own", %{tmp_dir: dir} do
      port = start_listener(dir)

      held = for _ <- 1..3, do: held(port, {198, 51, 100, 9})
      assert {:error, _closed} = connect(port, {198, 51, 100, 9})

      # D-263: the refusal counts toward an alert.
      now = Refusals.minute(DateTime.utc_now())
      counted = for({{_at, "198.51.100.9"}, n} <- Refusals.counts(now - 1, now + 1), do: n)
      assert Enum.sum(counted) >= 1

      assert {:ok, other} = connect(port, {198, 51, 100, 10})

      # One closed, its share is free again once the process that served it has gone.
      :ok = :ssl.close(hd(held))
      await_fewer({198, 51, 100, 9}, 3)
      assert {:ok, _again} = connect(port, {198, 51, 100, 9})
      :ssl.close(other)
    end

    test "refuses a client's renegotiation", %{tmp_dir: dir} do
      port = start_listener(dir)
      {:ok, socket} = connect(port, {203, 0, 113, 8}, versions: [:"tlsv1.2"])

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

    # #787: a connection the listener has served a request on, and still counts. One that is only
    # connected may still be in its handshake on the listener's side, past whose bound under load
    # the listener closes it, and counts one fewer.
    defp held(port, client) do
      assert {:ok, socket} = connect(port, client)
      :ok = :ssl.send(socket, "GET / HTTP/1.1\r\nhost: ehos.localhost\r\n\r\n")
      assert {:ok, "HTTP/1.1 200" <> _} = :ssl.recv(socket, 0, 5_000)
      socket
    end

    # Until the listeners count fewer than `count` connections of `client`: a closed connection is
    # forgotten when the process that served it ends, a moment after.
    defp await_fewer(client, count, attempts \\ 100) do
      counted = length(Registry.lookup(EhosWeb.TLSTransport.clients(), client))

      cond do
        counted < count -> :ok
        attempts == 0 -> flunk("the listener still counts #{counted} of #{inspect(client)}")
        true -> await_fewer_after(client, count, attempts)
      end
    end

    defp await_fewer_after(client, count, attempts) do
      Process.sleep(20)
      await_fewer(client, count, attempts - 1)
    end

    defp recv_all(socket, acc \\ "") do
      case :ssl.recv(socket, 0, 5_000) do
        {:ok, data} -> recv_all(socket, acc <> data)
        {:error, :closed} -> {:ok, acc}
        {:error, reason} -> {:error, reason}
      end
    end
  end
end
