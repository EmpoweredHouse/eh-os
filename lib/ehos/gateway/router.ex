defmodule Ehos.Gateway.Router do
  @moduledoc """
  The data gateway's one endpoint (D-149, D-179): `GET /v1/sessions/<id>/tunnel`, upgraded to a
  WebSocket with the subprotocol `ehos-tunnel.v1`, for a client whose TLS certificate holds the
  session's key. The TLS handshake has already refused a client without a certificate.

  Before the upgrade it refuses a malformed request (400) and a replica at its bound (429) with no
  call; asks the governance plane to resolve the tunnel with the fingerprint of the client's key,
  answering its refusal (403, 409 with the end reason, 429) or its silence (503); and connects to
  the session's instance, 502 when it cannot. The target is the governance plane's answer, never
  the request's. Each refusal is a JSON body `{"error": {"reason", "message"}}`.
  """

  use Plug.Router, copy_opts_to_assign: :gateway

  alias Ehos.Gateway.{Checker, Governance, Tunnel, Tunnels}

  plug :match
  plug :dispatch

  @subprotocol "ehos-tunnel.v1"
  @max_frame 1_048_576
  @connect_ms 5_000

  @impl true
  def init(opts),
    do: Keyword.validate!(opts, [:settings, tunnels: Tunnels, checker: Checker])

  get "/v1/sessions/:id/tunnel" do
    opts = conn.assigns.gateway

    with :ok <- websocket(conn),
         {:ok, session} <- session_id(id),
         {:ok, fingerprint} <- fingerprint(conn),
         :ok <- room(opts),
         tunnel = Ecto.UUID.generate(),
         {:ok, target} <- resolved(opts, session, fingerprint, tunnel),
         {:ok, socket} <- connected(opts, target, tunnel, session) do
      state = %{
        socket: socket,
        tunnel: tunnel,
        session: session,
        source: source(conn),
        expires_at: target.expires_at,
        tunnels: opts[:tunnels],
        checker: opts[:checker]
      }

      conn
      |> put_resp_header("sec-websocket-protocol", @subprotocol)
      |> WebSockAdapter.upgrade(Tunnel, state,
        max_frame_size: @max_frame,
        compress: false,
        timeout: :infinity
      )
      |> halt()
    else
      {:refuse, status, reason, message} -> refuse(conn, status, reason, message)
      {:refuse, status, reason, message, extra} -> refuse(conn, status, reason, message, extra)
    end
  end

  match _ do
    refuse(conn, 400, "malformed", "The data gateway serves GET /v1/sessions/<id>/tunnel alone.")
  end

  defp websocket(conn) do
    upgrade? = Enum.any?(get_req_header(conn, "upgrade"), &(String.downcase(&1) == "websocket"))

    protocols =
      conn
      |> get_req_header("sec-websocket-protocol")
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)

    if upgrade? and @subprotocol in protocols,
      do: :ok,
      else: {:refuse, 400, "malformed", "Open a WebSocket with the subprotocol #{@subprotocol}."}
  end

  defp session_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, ^id} -> {:ok, id}
      _other -> {:refuse, 400, "malformed", "That is not a session's identifier."}
    end
  end

  # D-179: only the key of the certificate the handshake proved the client holds.
  defp fingerprint(conn) do
    case Plug.Conn.get_peer_data(conn) do
      %{ssl_cert: der} when is_binary(der) ->
        {:Certificate, tbs, _algorithm, _signature} = :public_key.pkix_decode_cert(der, :plain)
        spki = :public_key.der_encode(:SubjectPublicKeyInfo, elem(tbs, 7))
        {:ok, :crypto.hash(:sha256, spki)}

      _none ->
        {:refuse, 400, "malformed", "Present the session's certificate."}
    end
  end

  defp room(opts) do
    if Tunnels.count(opts[:tunnels]) < opts[:settings].max_tunnels,
      do: :ok,
      else:
        {:refuse, 429, "too_many",
         "The data gateway holds all the tunnels it may. Try again later."}
  end

  defp resolved(opts, session, fingerprint, tunnel) do
    case Governance.current().resolve(opts[:settings], session, fingerprint, tunnel) do
      {:ok, target} ->
        {:ok, target}

      {:error, :refused} ->
        {:refuse, 403, "refused", "No session with that identifier holds this key."}

      {:error, :too_many} ->
        {:refuse, 429, "too_many", "The session has all its tunnels open."}

      {:error, {:ended, reason}} ->
        {:refuse, 409, "ended", "The session ended.", %{endReason: reason}}

      {:error, :unavailable} ->
        {:refuse, 503, "unavailable",
         "EHOS does not answer now. Open tunnels stay; try again later."}
    end
  end

  # A tunnel the instance refuses is reported closed, so the slot it was given is released.
  defp connected(opts, target, tunnel, session) do
    case :gen_tcp.connect(
           String.to_charlist(target.host),
           target.port,
           [:binary, active: false, nodelay: true],
           @connect_ms
         ) do
      {:ok, socket} ->
        {:ok, socket}

      {:error, _reason} ->
        Checker.closed(opts[:checker], tunnel, session)

        {:refuse, 502, "instance_unreachable",
         "The data gateway could not reach the session's database."}
    end
  end

  defp source(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()

  defp refuse(conn, status, reason, message, extra \\ %{}) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(
      status,
      Jason.encode!(%{error: Map.merge(%{reason: reason, message: message}, extra)})
    )
    |> halt()
  end
end
