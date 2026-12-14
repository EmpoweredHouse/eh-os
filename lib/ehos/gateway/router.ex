defmodule Ehos.Gateway.Router do
  @moduledoc """
  The data gateway's one endpoint (D-149, D-179): `GET /v1/sessions/<id>/tunnel`, upgraded to a
  WebSocket with the subprotocol `ehos-tunnel.v1`, for a client whose TLS certificate holds the
  session's key. The TLS handshake has already refused a client without a certificate.

  Before the upgrade it refuses a malformed request (400), a source address past its 60 requests a
  minute (429) and a replica whose places are all held (429, `Ehos.Gateway.Tunnels`) with no call;
  asks the governance plane to resolve the tunnel with the fingerprint of the client's key,
  answering its refusal (403, 409 with the end reason, 429) or its silence (503); and connects to
  the session's instance, 502 when it cannot. The target is the governance plane's answer, never
  the request's. Each refusal is D-179's JSON body, from `EhosTunnel.Protocol`, the package
  `ehosctl` shares (D-180).
  """

  use Plug.Router, copy_opts_to_assign: :gateway

  alias Ehos.Gateway.{Checker, Governance, Instance, Tunnel, Tunnels}
  alias EhosTunnel.Protocol

  plug :match
  plug :dispatch

  @connect_ms 5_000
  # D-149: requests are bounded per source address, before any call to the governance plane; a
  # client opens at most 3 tunnels a session, and opens them again after a close.
  @per_source 60
  @window_ms :timer.minutes(1)
  # Bandit bounds a frame with its header, and D-179 bounds its payload: a client's frame has at
  # most 14 bytes of header (2, an 8-byte length, a 4-byte mask).
  @max_frame_header 14

  @impl true
  def init(opts),
    do: Keyword.validate!(opts, [:settings, tunnels: Tunnels, checker: Checker])

  get "/v1/sessions/:id/tunnel" do
    opts = conn.assigns.gateway

    with :ok <- websocket(conn),
         {:ok, session} <- session_id(id),
         {:ok, fingerprint} <- fingerprint(conn),
         :ok <- within_bound(conn),
         tunnel = Ecto.UUID.generate(),
         :ok <- room(opts, tunnel),
         {:ok, target, socket} <- opened(opts, session, fingerprint, tunnel) do
      state = %{
        socket: socket,
        tunnel: tunnel,
        session: session,
        source: source(conn),
        expires_at: target.expires_at,
        checker: opts[:checker]
      }

      conn
      |> put_resp_header("sec-websocket-protocol", Protocol.subprotocol())
      |> WebSockAdapter.upgrade(Tunnel, state,
        max_frame_size: Protocol.max_frame_size() + @max_frame_header,
        # Bandit's default is 8 MB a message: a fragmented one holds no more than a frame here.
        max_fragmented_message_size: Protocol.max_frame_size(),
        compress: false,
        timeout: :infinity
      )
      |> halt()
    else
      {:refuse, reason, message} -> refuse(conn, reason, message)
      {:refuse, reason, message, end_reason} -> refuse(conn, reason, message, end_reason)
    end
  end

  match _ do
    refuse(conn, :malformed, "The data gateway serves GET /v1/sessions/<id>/tunnel alone.")
  end

  # The whole upgrade is checked before any call, so a request WebSockAdapter would refuse after the
  # resolve reserves no slot and opens no connection to the instance.
  defp websocket(conn) do
    protocols =
      conn
      |> get_req_header("sec-websocket-protocol")
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)

    with :ok <- WebSockAdapter.UpgradeValidation.validate_upgrade(conn),
         true <- Protocol.subprotocol() in protocols do
      :ok
    else
      _not_ours ->
        {:refuse, :malformed, "Open a WebSocket with the subprotocol #{Protocol.subprotocol()}."}
    end
  end

  defp within_bound(conn) do
    # Counted as the transport counts its connections: an IPv6 holder by its /64.
    key = "gateway:" <> EhosWeb.TLSTransport.client_address(conn.remote_ip)

    case Ehos.RateLimit.current().hit(key, @window_ms, @per_source, 1) do
      {:allow, _count} ->
        :ok

      {:deny, _retry_after_ms} ->
        {:refuse, :too_many, "This address opened too many tunnels in the last minute."}
    end
  end

  defp session_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, ^id} -> {:ok, id}
      _other -> {:refuse, :malformed, "That is not a session's identifier."}
    end
  end

  # D-179: only the key of the certificate the handshake proved the client holds.
  defp fingerprint(conn) do
    with %{ssl_cert: der} when is_binary(der) <- Plug.Conn.get_peer_data(conn),
         {:ok, spki} <- EhosTunnel.Certificate.spki(der) do
      {:ok, EhosTunnel.Key.fingerprint(spki)}
    else
      _none -> {:refuse, :malformed, "Present a certificate for the session's P-256 key."}
    end
  end

  # The place is reserved before the governance plane is asked, and held by this process, which
  # becomes the tunnel's at the upgrade: upgrades that arrive together never pass the bound (#2229).
  defp room(opts, tunnel) do
    case Tunnels.reserve(opts[:tunnels], tunnel, opts[:settings].max_tunnels) do
      :ok ->
        :ok

      :full ->
        {:refuse, :too_many, "The data gateway holds all the tunnels it may. Try again later."}
    end
  end

  # A tunnel refused after its place was reserved gives the place back. A resolved tunnel is open
  # from then on, so a check while it connects to the instance reports it and its slot stays.
  defp opened(opts, session, fingerprint, tunnel) do
    with {:ok, target} <- resolved(opts, session, fingerprint, tunnel),
         :ok = Tunnels.register(opts[:tunnels], tunnel, session),
         {:ok, socket} <- connected(opts, target, tunnel, session) do
      {:ok, target, socket}
    else
      refusal ->
        :ok = Tunnels.release(opts[:tunnels])
        refusal
    end
  end

  defp resolved(opts, session, fingerprint, tunnel) do
    case Governance.current().resolve(opts[:settings], session, fingerprint, tunnel) do
      {:ok, target} ->
        {:ok, target}

      {:error, :refused} ->
        {:refuse, :refused, "No session with that identifier holds this key."}

      {:error, :too_many} ->
        {:refuse, :too_many, "The session has all its tunnels open."}

      {:error, {:ended, reason}} ->
        {:refuse, :ended, "The session ended.", reason}

      {:error, :unavailable} ->
        {:refuse, :unavailable, "EHOS does not answer now. Open tunnels stay; try again later."}
    end
  end

  # A tunnel the instance refuses is reported closed, so the slot it was given is released.
  defp connected(opts, target, tunnel, session) do
    settings = opts[:settings]
    relay = {settings.relay, settings.relay_port}

    case Instance.current().connect(relay, target.host, target.port, @connect_ms) do
      {:ok, socket} ->
        {:ok, socket}

      {:error, _reason} ->
        Checker.closed(opts[:checker], tunnel, session)

        {:refuse, :instance_unreachable,
         "The data gateway could not reach the session's database."}
    end
  end

  defp source(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()

  defp refuse(conn, reason, message, end_reason \\ nil) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(
      Protocol.refusal_status(reason),
      Protocol.refusal_body(reason, message, end_reason)
    )
    |> halt()
  end
end
