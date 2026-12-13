defmodule Ehos.Mcp.EndpointTest do
  # The role's listener as an assistant reaches it: the metadata of each address, the token checked
  # through EHOS, and the tools over phantom_mcp's stateless protocol, with EHOS and the
  # applications mocked. phantom_mcp runs a request in the listener's own process, so the mocks are
  # global and the test is not async; Ehos.DataCase gives them back to private as each test ends.
  use Ehos.DataCase, async: false

  import Ehos.Mcp.EndpointClient
  import Ehos.McpFixtures
  import Hammox

  alias Ehos.Mcp.{ApplicationsMock, Checks, GovernanceMock}

  setup :set_mox_global
  setup :verify_on_exit!

  @staging "https://mcp.ehos.test/staging"

  setup do
    start_endpoint()
  end

  describe "the metadata" do
    test "names each address, EHOS as its sign-in, and the two scopes", c do
      conn = get(c, "/.well-known/oauth-protected-resource")

      assert conn.status == 200

      assert conn.body == %{
               "resource" => "https://mcp.ehos.test/",
               "authorization_servers" => ["https://ehos.test"],
               "scopes_supported" => ["ehos.mcp.read", "ehos.mcp.write"],
               "bearer_methods_supported" => ["header"],
               "resource_name" => "EHOS"
             }

      conn = get(c, "/.well-known/oauth-protected-resource/staging")
      assert conn.body["resource"] == @staging
    end

    test "is not served for a path in another form", c do
      for path <- [
            "/.well-known/oauth-protected-resource/Staging",
            "/.well-known/oauth-protected-resource/staging/more",
            "/.well-known/openid-configuration",
            "/staging/more",
            "/-staging"
          ] do
        assert get(c, path).status == 404, path
      end
    end

    test "answers an OPTIONS only as a browser's preflight", c do
      conn =
        Req.request!(
          method: :options,
          url: c.url <> "/.well-known/oauth-protected-resource/staging",
          retry: false
        )

      assert conn.status == 404
    end
  end

  describe "the token" do
    test "without one, the role answers 401 naming the metadata of the address and both scopes, so a client can ask for change access",
         c do
      conn = mcp(c, "/staging", nil, list_tools())

      assert conn.status == 401

      assert conn.headers["www-authenticate"] == [
               ~s(Bearer error="invalid_token", error_description="missing or malformed Authorization header", resource_metadata="https://mcp.ehos.test/.well-known/oauth-protected-resource/staging", scope="ehos.mcp.read ehos.mcp.write")
             ]
    end

    test "a token for another address, or one already ended, is refused without asking EHOS", c do
      token = token(%{"aud" => "https://mcp.ehos.test/"})

      assert mcp(c, "/staging", token, list_tools()).status == 401
      assert mcp(c, "/", token(), list_tools()).status == 401

      ended = token(%{"exp" => System.os_time(:second) - 1})
      assert mcp(c, "/staging", ended, list_tools()).status == 401
    end

    test "a token is read as attesto reads it, whatever the scheme's case and the spaces", c do
      token = token()
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      conn = mcp(c, "/staging", {"bearer  ", token <> " "}, call("find", %{}))

      assert conn.status == 200
      assert %{"total" => 2} = text(conn)
    end

    test "a token EHOS refuses is refused, and one it cannot check answers 503", c do
      expect(GovernanceMock, :view, fn _settings, _token -> {:error, :invalid_grant} end)
      assert mcp(c, "/staging", token(), list_tools()).status == 401

      expect(GovernanceMock, :view, fn _settings, _token -> {:error, :unavailable} end)
      assert mcp(c, "/staging", token(), list_tools()).status == 503
    end

    test "a body past 256 KiB is refused 413", c do
      expect(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
      text = String.duplicate("a", 262_144)

      assert mcp(c, "/staging", token(), call("find", %{"text" => text})).status == 413
    end

    test "a view EHOS finds too large is no refusal of the token: each call says why it fails",
         c do
      token = token()
      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:error, :view_too_large} end)

      assert c |> mcp("/staging", token, call("find", %{})) |> tool_error() ==
               "Your view of this environment is larger than the MCP server reads: " <>
                 "the applications you hold roles in open too much to an assistant together. " <>
                 "Ask the owner of the installation to reduce the roles you hold here."
    end

    test "a featured tool says the view is too large, not that it is closed", c do
      token = token()
      stub(GovernanceMock, :view, fn _settings, ^token -> {:error, :view_too_large} end)

      assert c |> mcp("/staging", token, call("billing__issue_invoice", %{})) |> tool_error() ==
               "Your view of this environment is larger than the MCP server reads: " <>
                 "the applications you hold roles in open too much to an assistant together. " <>
                 "Ask the owner of the installation to reduce the roles you hold here."
    end

    test "a token without the read scope is refused", c do
      token = token(%{"scope" => "ehos.mcp.write"})
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      assert mcp(c, "/staging", token, list_tools()).status == 403
    end
  end

  describe "the requests one person holds open" do
    test "past 4 on a replica, the next is answered 429 at once, and another person's is served",
         c do
      busy = token(%{"sub" => "person_busy"})
      other = token()
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
      hold_open(c, "person_busy", 4)

      conn = mcp(c, "/staging", busy, list_tools())
      assert {conn.status, conn.headers["retry-after"]} == {429, ["1"]}

      assert mcp(c, "/staging", other, list_tools()).status == 200
    end

    test "counts a person's requests by the person alone, whatever the client", c do
      other_client = token(%{"sub" => "person_busy", "client_id" => "another-assistant"})
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
      hold_open(c, "person_busy", 4)

      assert mcp(c, "/staging", other_client, list_tools()).status == 429
    end

    test "a request that ends gives its place back", c do
      busy = token(%{"sub" => "person_busy"})
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
      hold_open(c, "person_busy", 3)

      assert mcp(c, "/staging", busy, list_tools()).status == 200
      assert mcp(c, "/staging", busy, list_tools()).status == 200
    end
  end

  describe "a page in a browser" do
    @allowed "http://127.0.0.1:6274"
    @refused "https://elsewhere.test"

    setup do
      start_endpoint(origins: [@allowed])
    end

    test "passes the preflight of an address and of its metadata from an origin the setting lists, before the token check",
         c do
      for path <- ["/staging", "/", "/.well-known/oauth-protected-resource/staging"] do
        conn = preflight(c, path, @allowed)

        assert conn.status == 204, path
        assert conn.headers["access-control-allow-origin"] == [@allowed], path
        assert conn.headers["access-control-allow-methods"] == ["GET,POST,DELETE,OPTIONS"], path

        assert conn.headers["access-control-allow-headers"] == [
                 "authorization, content-type, mcp-protocol-version"
               ],
               path

        refute Map.has_key?(conn.headers, "access-control-allow-credentials"), path
      end
    end

    test "reads the 401 challenge and the metadata from an origin the setting lists", c do
      conn = mcp_from(c, "/staging", @allowed, nil)

      assert conn.status == 401
      assert conn.headers["access-control-allow-origin"] == [@allowed]
      assert "www-authenticate" in exposed(conn)
      assert [_challenge] = conn.headers["www-authenticate"]

      conn = get_from(c, "/.well-known/oauth-protected-resource/staging", @allowed)

      assert conn.status == 200
      assert conn.headers["access-control-allow-origin"] == [@allowed]
      assert conn.body["resource"] == @staging
    end

    test "reads the tools with a token from an origin the setting lists", c do
      token = token()
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      conn = mcp_from(c, "/staging", @allowed, token)

      assert conn.status == 200
      assert conn.headers["access-control-allow-origin"] == [@allowed]
      refute Map.has_key?(conn.headers, "access-control-allow-credentials")
      assert length(result(conn)["tools"]) == 4
    end

    test "gives no other origin the preflight, the challenge or the metadata, and refuses its calls",
         c do
      for path <- ["/staging", "/.well-known/oauth-protected-resource/staging"] do
        conn = preflight(c, path, @refused)
        refute Map.has_key?(conn.headers, "access-control-allow-origin"), path
      end

      conn = mcp_from(c, "/staging", @refused, nil)
      assert conn.status == 401
      refute Map.has_key?(conn.headers, "access-control-allow-origin")

      conn = get_from(c, "/.well-known/oauth-protected-resource/staging", @refused)
      refute Map.has_key?(conn.headers, "access-control-allow-origin")

      token = token()
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      conn = mcp_from(c, "/staging", @refused, token)
      assert conn.status == 403
      refute Map.has_key?(conn.headers, "access-control-allow-origin")
    end

    test "varies the metadata by origin, so a cache keeps the allowed page's copy apart", c do
      path = "/.well-known/oauth-protected-resource/staging"

      assert "origin" in get_from(c, path, @allowed).headers["vary"]
      assert "origin" in get_from(c, path, @refused).headers["vary"]
      assert "origin" in get(c, path).headers["vary"]
    end

    test "gives no origin at all where the setting lists none", c do
      c = Map.merge(c, start_endpoint())

      conn = preflight(c, "/staging", @allowed)
      refute Map.has_key?(conn.headers, "access-control-allow-origin")

      conn = mcp_from(c, "/staging", @allowed, nil)
      assert conn.status == 401
      refute Map.has_key?(conn.headers, "access-control-allow-origin")
    end
  end

  describe "the tools" do
    test "are the four read tools, with no argument that names an environment", c do
      token = token()
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      conn = mcp(c, "/staging", token, list_tools())
      assert conn.status == 200
      tools = result(conn)["tools"]

      assert tools |> Enum.map(& &1["name"]) |> Enum.sort() == [
               "describe",
               "explain",
               "find",
               "query"
             ]

      for tool <- tools,
          do: refute(Map.has_key?(tool["inputSchema"]["properties"] || %{}, "environment"))
    end

    test "find, describe and explain read the view once for a run of calls", c do
      token = token()
      expect(GovernanceMock, :view, 1, fn _settings, ^token -> {:ok, view()} end)

      found = c |> mcp("/staging", token, call("find", %{"text" => "invoices"})) |> text()
      assert %{"total" => 1, "found" => [%{"capability" => "billing.open_invoices"}]} = found

      described =
        c
        |> mcp(
          "/staging",
          token,
          call("describe", %{"application" => "billing", "capability" => "billing.open_invoices"})
        )
        |> text()

      assert described["guidance"] == "Ask for the customer first."

      explained =
        c
        |> mcp(
          "/staging",
          token,
          call("explain", %{"application" => "billing", "id" => "billing.dunning"})
        )
        |> text()

      assert explained["kind"] == "process"
    end

    test "query sends the application's query with the person's credential, exchanged once", c do
      token = token()
      address = "https://billing.staging.ehos.test"
      arguments = %{"customer_id" => "c-7", "status" => ["late"]}

      # Once to check the token, then again for each query.
      expect(GovernanceMock, :view, 3, fn _settings, ^token -> {:ok, view()} end)

      expect(GovernanceMock, :exchange, 1, fn _settings, ^token, ^address ->
        {:ok, %{token: "the-credential", expires_in: 600}}
      end)

      expect(ApplicationsMock, :query, 2, fn _settings,
                                             ^address,
                                             "billing.open_invoices",
                                             [{"customer_id", "c-7"}, {"status", "late"}],
                                             "the-credential" ->
        {:ok, 200, %{"invoices" => [%{"id" => "i-1"}]}}
      end)

      call =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => arguments
        })

      for _run <- 1..2 do
        assert c |> mcp("/staging", token, call) |> text() == %{"invoices" => [%{"id" => "i-1"}]}
      end
    end

    test "query refuses a capability hidden a moment ago, while the role holds a credential that carries it",
         c do
      token = token()
      address = "https://billing.staging.ehos.test"

      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:ok, view()} end)
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([])} end)

      expect(GovernanceMock, :exchange, fn _settings, ^token, ^address ->
        {:ok, %{token: "the-credential", expires_in: 600}}
      end)

      expect(ApplicationsMock, :query, 1, fn _settings, _address, _query, _pairs, _credential ->
        {:ok, 200, %{"invoices" => []}}
      end)

      call =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => %{"customer_id" => "c-7"}
        })

      assert c |> mcp("/staging", token, call) |> text() == %{"invoices" => []}

      assert c |> mcp("/staging", token, call) |> tool_error() ==
               "billing has no capability billing.open_invoices open to you. Use find to see what it opens."
    end

    test "query does not use a credential that ends before a call could reach the application",
         c do
      token = token()
      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:ok, view()} end)

      # It lasts no longer than the margin the role keeps before a credential ends.
      expect(GovernanceMock, :exchange, fn _settings, ^token, _address ->
        {:ok, %{token: "the-credential", expires_in: 5}}
      end)

      call =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => %{"customer_id" => "c-7"}
        })

      assert c |> mcp("/staging", token, call) |> tool_error() ==
               "EHOS does not answer. Try again in a minute."
    end

    test "query cuts an answer larger than the model reads at a whole character", c do
      token = token()
      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:ok, view()} end)

      expect(GovernanceMock, :exchange, fn _settings, ^token, _address ->
        {:ok, %{token: "the-credential", expires_in: 600}}
      end)

      expect(ApplicationsMock, :query, fn _settings, _address, _capability, _pairs, _credential ->
        {:ok, 200, %{"a" => String.duplicate("ż", 40_000)}}
      end)

      call =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => %{"customer_id" => "c-7"}
        })

      assert %{"content" => [%{"text" => text}]} = c |> mcp("/staging", token, call) |> result()
      assert String.valid?(text)
      assert String.ends_with?(text, " … (cut: the answer is larger than the role shows)")

      assert byte_size(text) <=
               65_536 + byte_size(" … (cut: the answer is larger than the role shows)")
    end

    test "query returns the schema's error, and the application's refusal, to the model", c do
      token = token()
      expect(GovernanceMock, :view, 3, fn _settings, ^token -> {:ok, view()} end)

      expect(GovernanceMock, :exchange, fn _settings, ^token, _address ->
        {:ok, %{token: "the-credential", expires_in: 600}}
      end)

      expect(ApplicationsMock, :query, fn _settings, _address, _query, _pairs, _credential ->
        {:ok, 403, %{"error" => "forbidden"}}
      end)

      wrong =
        call("query", %{"application" => "billing", "capability" => "billing.open_invoices"})

      assert "The arguments do not hold to the capability's input schema: " <> _ =
               c |> mcp("/staging", token, wrong) |> tool_error()

      right =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => %{"customer_id" => "c-7"}
        })

      assert c |> mcp("/staging", token, right) |> tool_error() ==
               ~s(The application refused the query \(403\): {"error":"forbidden"})
    end

    test "query refuses a person's third check while two run, and names another reason first",
         c do
      token = token(%{"sub" => "person-busy"})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)
      holders = for _ <- 1..2, do: hold_check(c.checks, "person-busy")

      busy =
        call("query", %{
          "application" => "billing",
          "capability" => "billing.open_invoices",
          "arguments" => %{"customer_id" => "c-7"}
        })

      assert c |> mcp("/staging", token, busy) |> tool_error() == Checks.refusal()

      unknown = call("query", %{"application" => "billing", "capability" => "billing.nothing"})

      assert c |> mcp("/staging", token, unknown) |> tool_error() ==
               "billing has no capability billing.nothing open to you. Use find to see what it opens."

      Enum.each(holders, &send(&1, :release))
    end
  end

  # `count` requests of `person` open on the replica, each held by a process of its own.
  defp hold_open(c, person, count) do
    for _request <- 1..count do
      test = self()

      spawn_link(fn ->
        {:ok, _owner} = Registry.register(c.in_flight, person, nil)
        send(test, :holding)
        Process.sleep(:infinity)
      end)

      assert_receive :holding
    end
  end
end
