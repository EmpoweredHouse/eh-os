defmodule Ehos.Mcp.Endpoint do
  @moduledoc """
  The `mcp` role's HTTP listener (D-214, D-215): one address for each environment, each an OAuth
  protected resource with metadata of its own (RFC 9728).

    * `GET /.well-known/oauth-protected-resource` and
      `GET /.well-known/oauth-protected-resource/<environment>`: the metadata of the address
      `https://mcp.<host>/` (production's) and `https://mcp.<host>/<environment>`, naming EHOS
      as the authorization server and the two scopes.
    * `/` and `/<environment>`: the MCP endpoint of that address, behind attesto's
      `Attesto.Plug.ProtectResource`, which takes only an assistant token for that address, with
      the read scope. It answers 401 with the metadata's address and both scopes to a request
      without such a token, so a client can ask for change access, and 403 naming the read scope
      to a token without it. Then the JSON body, at most 256 KiB, and phantom_mcp's Streamable
      HTTP, with the tools of Ehos.Mcp.Router:
      `command` too under the write scope, and the person's featured tools.

  A page in a browser at an origin the `origins` setting lists reads all of it: `CORSPlug`
  answers its preflight before the token check, and the metadata and the 401 challenge carry the
  CORS headers, with `www-authenticate` exposed. No other origin gets them, and phantom_mcp
  refuses its calls. The role reads no cookie, so an origin it allows can send only a token its
  page holds.

  The role does not know which environments exist: it answers the metadata of any address in the
  one form, and an assistant token is for an environment only while EHOS says so
  (`Ehos.Mcp.Access`). Every other path is 404.

  A person who holds #{Ehos.Mcp.InFlight.limit()} requests open on the replica is answered 429 at
  once, after the token check and before the body is read (`Ehos.Mcp.InFlight`).

  Takes `settings:`, `views:` and `credentials:`, as `Ehos.Mcp.Access` names them, `checks:`, the
  registry of `Ehos.Mcp.Checks`, which the tools read with them, `rate:`, the limits of
  `Ehos.Mcp.Rate`, and `in_flight:`, the registry of `Ehos.Mcp.InFlight`.
  """

  @behaviour Plug

  import Plug.Conn

  alias Attesto.Plug.{Authenticate, ProtectResource}
  alias Ehos.Mcp.{Access, InFlight, Router, Settings}

  @well_known ".well-known"
  @metadata "oauth-protected-resource"
  @read "ehos.mcp.read"
  @scopes ["ehos.mcp.read", "ehos.mcp.write"]
  # The same form as EHOS reads an environment's name from an address (`Ehos.Credentials`).
  @environment ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/
  @max_environment 63
  @max_request 262_144
  @busy "You have #{Ehos.Mcp.InFlight.limit()} requests open on this server. Wait for one to end."

  @impl true
  def init(opts) do
    %Settings{} = settings = Keyword.fetch!(opts, :settings)
    access = Keyword.take(opts, [:settings, :views, :credentials, :checks])

    %{
      settings: settings,
      access: access,
      rate: Keyword.fetch!(opts, :rate),
      in_flight: Keyword.fetch!(opts, :in_flight),
      cors:
        CORSPlug.init(
          origin: settings.origins,
          credentials: false,
          methods: ["GET", "POST", "DELETE", "OPTIONS"],
          headers: ["*"],
          expose: ["www-authenticate", "mcp-session-id", "mcp-protocol-version"],
          max_age: 600
        ),
      protection:
        ProtectResource.init(
          config: Attesto.Config.new(config(settings)),
          verify: {Access, :verify, [access]},
          resource_audience: {__MODULE__, :resource},
          resource_metadata_url: {__MODULE__, :metadata_url},
          scopes: [@read],
          # An MCP client asks for the scopes the challenge names before scopes_supported, and
          # `command` is listed only under the write scope: a challenge naming read alone would
          # leave the person no write to consent to. The consent page still offers read first.
          challenge_scopes: @scopes
        ),
      # Read once the token is checked, so a request without one costs no parsing.
      parsers:
        Plug.Parsers.init(
          parsers: [:json],
          pass: ["application/json", "text/event-stream"],
          json_decoder: Jason,
          length: @max_request
        ),
      mcp:
        Phantom.Plug.init(
          router: Router,
          origins: settings.origins,
          max_request_size: @max_request
        )
    }
  end

  @impl true
  def call(conn, state) do
    case route(conn.method, conn.path_info) do
      :none -> conn |> send_resp(404, "not found") |> halt()
      route -> conn |> CORSPlug.call(state.cors) |> answer(route, state)
    end
  end

  # CORSPlug has answered a preflight.
  defp answer(%Plug.Conn{halted: true} = conn, _route, _state), do: conn
  # The metadata answers only a GET, and an OPTIONS only as a preflight.
  defp answer(%Plug.Conn{method: "OPTIONS"} = conn, {:metadata, _target}, _state),
    do: conn |> send_resp(404, "not found") |> halt()

  defp answer(conn, {:metadata, target}, state), do: metadata(conn, state.settings, target)
  defp answer(conn, {:mcp, target}, state), do: mcp(conn, state, target)

  defp route(method, [@well_known, @metadata]) when method in ["GET", "OPTIONS"],
    do: {:metadata, :root}

  defp route(method, [@well_known, @metadata, name]) when method in ["GET", "OPTIONS"],
    do: if(environment?(name), do: {:metadata, {:name, name}}, else: :none)

  defp route(_method, []), do: {:mcp, :root}
  defp route(_method, [name]), do: if(environment?(name), do: {:mcp, {:name, name}}, else: :none)
  defp route(_method, _path), do: :none

  defp environment?(name),
    do: byte_size(name) <= @max_environment and Regex.match?(@environment, name)

  defp metadata(conn, settings, target) do
    document = %{
      resource: address(settings, target),
      authorization_servers: [settings.issuer],
      scopes_supported: @scopes,
      bearer_methods_supported: ["header"],
      resource_name: "EHOS"
    }

    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "public, max-age=3600")
    # An allowed origin's copy carries CORS headers, and any other copy does not.
    |> put_resp_header("vary", "origin")
    |> send_resp(200, Jason.encode!(document))
    |> halt()
  end

  defp mcp(conn, state, target) do
    address = address(state.settings, target)

    conn =
      conn
      |> put_private(:ehos_mcp_resource, address)
      |> put_private(:ehos_mcp_metadata, metadata_address(state.settings, target))
      |> ProtectResource.call(state.protection)

    if conn.halted, do: conn, else: held(conn, state, address)
  end

  defp held(conn, state, address) do
    token = bearer(conn)
    # attesto has verified it through Access.verify/4, which read the same claims.
    {:ok, claims} = Access.claims(token)

    state.in_flight
    |> InFlight.hold(claims["sub"], fn -> served(conn, state, token, claims, address) end)
    |> answered(conn)
  end

  defp answered(:busy, conn), do: busy(conn)
  defp answered(%Plug.Conn{} = served, _conn), do: served

  defp busy(conn) do
    conn
    |> put_resp_header("retry-after", "1")
    |> put_resp_content_type("text/plain")
    |> send_resp(429, @busy)
    |> halt()
  end

  defp served(conn, state, token, claims, address) do
    conn
    |> Plug.Parsers.call(state.parsers)
    |> put_private(:ehos_mcp, %{
      token: token,
      claims: claims,
      opts: state.access,
      rate: state.rate,
      address: address
    })
    # phantom_mcp allows credentials to the origins it allows; the role reads none, so it
    # allows them nowhere, as its preflight says.
    |> register_before_send(&delete_resp_header(&1, "access-control-allow-credentials"))
    |> Phantom.Plug.call(state.mcp)
  end

  @doc "The address `conn` was sent to, the audience an assistant token must name there."
  @spec resource(Plug.Conn.t()) :: String.t()
  def resource(conn), do: conn.private.ehos_mcp_resource

  @doc "The address of the metadata of the address `conn` was sent to (RFC 9728 §3.1)."
  @spec metadata_url(Plug.Conn.t()) :: String.t()
  def metadata_url(conn), do: conn.private.ehos_mcp_metadata

  @doc "The address of `target` on the role, in its one form (D-215)."
  @spec address(Settings.t(), :root | {:name, String.t()}) :: String.t()
  def address(settings, :root), do: "https://#{Settings.host(settings)}/"
  def address(settings, {:name, name}), do: "https://#{Settings.host(settings)}/#{name}"

  defp metadata_address(settings, :root),
    do: "https://#{Settings.host(settings)}/#{@well_known}/#{@metadata}"

  defp metadata_address(settings, {:name, name}),
    do: "https://#{Settings.host(settings)}/#{@well_known}/#{@metadata}/#{name}"

  # attesto's plug has checked it as a bearer token in the header; read with attesto's own parser,
  # so a scheme in another case or a space around the token reads as it did there.
  defp bearer(conn) do
    [value] = get_req_header(conn, "authorization")
    {:ok, :bearer, token} = Authenticate.parse_authorization(value)
    token
  end

  defp config(settings) do
    [
      issuer: settings.issuer,
      audience: address(settings, :root),
      keystore: Ehos.Mcp.Keystore,
      principal_kinds: [Attesto.PrincipalKind.new("person", "person_")]
    ]
  end
end
