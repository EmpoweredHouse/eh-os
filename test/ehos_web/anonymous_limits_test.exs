defmodule EhosWeb.AnonymousLimitsTest do
  @moduledoc """
  D-262: a caller who has not proved who it is gets 429 past a number of requests a minute from one
  address, and nobody else at that address does.
  """
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.RateLimits, only: [stub_hits: 0]

  alias EhosWeb.{AddressRanges, AnonymousCalls}

  @refused_token %{"grant_type" => "refresh_token", "client_id" => "nobody"}

  # What answers a caller without a credential and is not counted: an OPTIONS that EHOS answers with
  # nothing, for no more than a refusal would cost.
  @uncounted [{:options, "/oauth/token"}, {:options, "/oauth/revoke"}]

  setup do
    # An address of the test's own, since the counts are the node's.
    <<a, b, c>> = :crypto.strong_rand_bytes(3)
    Hammox.stub(EhosWeb.SettingsMock, :client_addresses?, fn -> true end)
    %{address: {10, a, b, c}}
  end

  describe "past a group's limit, 429 says when to try again, for" do
    for {method, path, params} <- [
          {:get, "/", %{}},
          {:get, "/people/log-in", %{}},
          {:get, "/people/log-in/no-such-link", %{}},
          {:get, "/people/reset-password", %{}},
          {:post, "/people/passkey-options", %{}},
          {:post, "/people/log-in", %{"person" => %{"email" => "a@example.com"}}},
          {:get, "/oauth/authorize", %{}},
          {:get, "/oauth/end_session", %{}}
        ] do
      test "a page: #{method} #{path}", %{address: address} do
        spend(address, :pages, 600)

        assert address
               |> visitor()
               |> call(unquote(method), unquote(path), unquote(Macro.escape(params)))
               |> refused_page() =~
                 "Too many requests from your network"
      end
    end

    test "the last request that is allowed, and the first that is not", %{address: address} do
      spend(address, :pages, 599)

      assert address |> visitor() |> get("/people/log-in") |> html_response(200)
      assert address |> visitor() |> get("/people/log-in") |> refused_page()
    end

    test "a form without its CSRF token, which counts too", %{address: address} do
      spend(address, :pages, 599)

      assert_error_sent 403, fn -> address |> visitor() |> post("/people/log-in", %{}) end
      assert address |> visitor() |> post("/people/log-in", %{}) |> refused_page()
    end

    for path <- ["/people/log-in/link", "/people/reset-password"] do
      test "a form that mails a link: #{path}", %{address: address} do
        spend(address, :mail, 30)
        params = %{"person" => %{"email" => "a@example.com"}}

        # The page itself has room, and the check of the token is on.
        page = address |> visitor() |> get("/people/log-in")
        assert html = html_response(page, 200)

        [token | _more] =
          html
          |> LazyHTML.from_document()
          |> LazyHTML.query("meta[name=csrf-token]")
          |> LazyHTML.attribute("content")

        assert page
               |> recycle()
               |> from(address)
               |> post(unquote(path), Map.put(params, "_csrf_token", token))
               |> refused_page()
      end
    end

    for {group, path} <- [
          keys: "/.well-known/jwks.json",
          keys: "/.well-known/ehos-issuer",
          keys: "/.well-known/openid-configuration",
          schemas: "/schemas/ehos.yaml/v1.json"
        ] do
      test "a public document: #{path}", %{address: address} do
        spend(address, unquote(group), 600)

        assert %{
                 "error" => "too_many_calls",
                 "message" => "Too many calls. Try again in " <> _wait
               } =
                 address |> visitor() |> get(unquote(path)) |> refused() |> json_response(429)
      end
    end

    test "a refused credential of the API", %{address: address} do
      assert address |> bearer("wrong") |> get("/api/v1/people") |> json_response(401)
      spend(address, :refused_credentials, 599)

      assert %{"error" => "too_many_calls"} =
               address
               |> bearer("wrong")
               |> get("/api/v1/people")
               |> refused()
               |> json_response(429)
    end

    for {method, path, params} <- [
          {:post, "/oauth/token", @refused_token},
          {:post, "/oauth/revoke", @refused_token},
          {:post, "/oauth/revoke", %{"client_id" => "ehosctl", "token" => "ends-nothing"}},
          {:get, "/oauth/userinfo", %{}},
          {:post, "/oauth/userinfo", %{"access_token" => "wrong"}}
        ] do
      test "OAuth: #{method} #{path} with #{inspect(Map.keys(params))}", %{address: address} do
        params = unquote(Macro.escape(params))

        first = address |> visitor() |> call(unquote(method), unquote(path), params)
        assert first.status in [200, 400, 401]

        spend(address, :refused_credentials, 599)

        conn = address |> visitor() |> call(unquote(method), unquote(path), params) |> refused()

        assert json_response(conn, 429) == %{
                 "error" => "slow_down",
                 "error_description" => "too many refused requests from this address"
               }

        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end
    end
  end

  test "each route that answers a caller with no credential counts it", %{address: address} do
    deny_anonymous()
    routes = for %{verb: verb, path: path} <- EhosWeb.Router.__routes__(), do: {verb, path}
    assert length(routes) > 200

    uncounted =
      for {verb, path} <- routes, answered_past_limit?(address, verb, path), do: {verb, path}

    assert Enum.sort(uncounted) == Enum.sort(@uncounted)
  end

  describe "what another site's page loads" do
    test "is refused and not counted, whether an image or a frame", %{address: address} do
      spend(address, :pages, 599)

      for dest <- ["image", "iframe", "empty"], path <- ["/people/log-in", "/oauth/authorize"] do
        conn = address |> visitor() |> fetched("cross-site", dest) |> get(path)
        assert response(conn, 403) == ""
      end

      # The one request that is left is still there for a link followed from another site.
      conn = address |> visitor() |> fetched("cross-site", "document") |> get("/people/log-in")
      assert html_response(conn, 200)
    end

    test "is refused for a public document too, but not to a page on this computer",
         %{address: address} do
      for {group, path} <- [
            keys: "/.well-known/openid-configuration",
            schemas: "/schemas/ehos.yaml/v1.json"
          ] do
        spend(address, group, 599)
        conn = address |> visitor() |> fetched("cross-site", "image") |> get(path)
        assert response(conn, 403) == ""
        assert address |> visitor() |> get(path) |> json_response(200)
      end

      # The MCP Inspector, which reads the metadata from its own origin.
      Hammox.stub(EhosWeb.SettingsMock, :client_addresses?, fn -> false end)

      assert address
             |> visitor()
             |> fetched("cross-site", "empty")
             |> put_req_header("origin", "http://127.0.0.1:6274")
             |> get("/.well-known/openid-configuration")
             |> json_response(200)
    end

    test "is counted when it comes from the console's own page", %{address: address} do
      spend(address, :pages, 600)

      conn = address |> visitor() |> fetched("same-origin", "empty")
      assert conn |> post("/people/passkey-options") |> refused_page()
    end
  end

  describe "while the address is past every limit, EHOS still answers" do
    setup :deny_anonymous

    test "a signed-in person", %{address: address, conn: conn} do
      conn = conn |> log_in_person(person_fixture()) |> from(address)

      assert conn |> get("/account/profile") |> html_response(200)
    end

    test "a browser that remembers a person, by that cookie alone", %{address: address} do
      signed_in =
        address
        |> visitor()
        |> remembered(person_fixture())
        |> get("/account/profile")

      assert html_response(signed_in, 200)
    end

    test "nobody whose cookie EHOS did not sign", %{address: address} do
      name = EhosWeb.Endpoint.cookie_name("ehos_web_person_remember_me", false)

      assert address
             |> visitor()
             |> put_req_cookie(name, "made-up")
             |> get("/people/log-in")
             |> refused_page()
    end

    test "a good credential of the API", %{address: address} do
      {:ok, %{token: credential}} = ehos_credential(person_fixture())

      assert address |> bearer(credential) |> get("/api/v1/me/roles") |> json_response(200)
    end

    test "an address the installation lists", %{address: address} do
      {:ok, ranges} = AddressRanges.parse("10.0.0.0/8")
      Hammox.stub(EhosWeb.SettingsMock, :uncounted_addresses, fn -> ranges end)

      assert address |> visitor() |> get("/people/log-in") |> html_response(200)
      assert address |> visitor() |> get("/.well-known/jwks.json") |> json_response(200)
      assert address |> visitor() |> get("/api/v1/people") |> json_response(401)
    end

    test "everyone where TLS ends at a proxy in front", %{address: address} do
      Hammox.stub(EhosWeb.SettingsMock, :client_addresses?, fn -> false end)

      assert address |> visitor() |> get("/people/log-in") |> html_response(200)
    end
  end

  test "each group has a count of its own, and so has each address", %{address: address} do
    stub_hits()
    counted = address |> :inet.ntoa() |> to_string()

    assert address |> visitor() |> get("/people/log-in") |> html_response(200)
    pages = "anonymous:pages:" <> counted
    assert_received {:hit, ^pages, 60_000, 600, 1}

    assert address |> bearer("wrong") |> get("/api/v1/people") |> json_response(401)
    credentials = "anonymous:refused_credentials:" <> counted
    assert_received {:hit, ^credentials, 60_000, 600, 1}
  end

  defp visitor(address), do: from(build_conn(), address)

  # With the check of a form's token on, as a browser meets it.
  defp from(conn, address),
    do: Plug.Conn.put_private(%{conn | remote_ip: address}, :plug_skip_csrf_protection, false)

  # As a browser says where a request comes from and what it is for.
  defp fetched(conn, site, dest) do
    conn |> put_req_header("sec-fetch-site", site) |> put_req_header("sec-fetch-dest", dest)
  end

  defp bearer(address, credential),
    do: address |> visitor() |> put_req_header("authorization", "Bearer " <> credential)

  defp call(conn, :post, "/oauth/" <> _rest = path, params) do
    conn
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(path, URI.encode_query(params))
  end

  defp call(conn, method, path, params), do: dispatch(conn, @endpoint, method, path, params)

  defp remembered(conn, person) do
    _ = Ehos.Authority.bind_member(person)
    name = EhosWeb.Endpoint.cookie_name("ehos_web_person_remember_me", false)
    secret = EhosWeb.Endpoint.config(:secret_key_base)
    token = person_session_token(person)

    signed =
      %{build_conn() | secret_key_base: secret}
      |> put_resp_cookie(name, token, sign: true)
      |> Map.fetch!(:resp_cookies)
      |> get_in([name, :value])

    put_req_cookie(conn, name, signed)
  end

  defp spend(address, group, times) do
    key = "anonymous:#{group}:#{:inet.ntoa(address)}"
    limit = AnonymousCalls.limit(group)
    assert {:allow, _count} = Ehos.RateLimitImpl.hit(key, 60_000, limit, times)
  end

  defp deny_anonymous(_context \\ %{}) do
    Hammox.stub(Ehos.RateLimitMock, :hit, fn
      "anonymous:" <> _key, _window_ms, _limit, _increment -> {:deny, 29_500}
      key, window_ms, limit, increment -> Ehos.RateLimitImpl.hit(key, window_ms, limit, increment)
    end)

    :ok
  end

  defp answered_past_limit?(address, verb, path) do
    method = if verb == :*, do: :get, else: verb
    path = String.replace(path, ~r/[:*][a-z_]+/, "x")

    address |> visitor() |> call(method, path, %{}) |> Map.fetch!(:status) != 429
  end

  defp refused(conn) do
    assert [seconds] = get_resp_header(conn, "retry-after")
    assert String.to_integer(seconds) in 1..60
    assert get_resp_header(conn, "connection") == ["close"]
    conn
  end

  defp refused_page(conn), do: conn |> refused() |> html_response(429)
end
