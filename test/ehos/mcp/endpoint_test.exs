defmodule Ehos.Mcp.EndpointTest do
  # The role's listener as an assistant reaches it: the metadata of each address, the token checked
  # through EHOS, and the tools over phantom_mcp's stateless protocol, with EHOS and the
  # applications mocked. phantom_mcp runs a request in the listener's own process, so the mocks are
  # global and the test is not async; Ehos.DataCase gives them back to private as each test ends.
  use Ehos.DataCase, async: false

  import Ehos.McpFixtures
  import Hammox

  alias Ehos.Mcp.{ApplicationsMock, Endpoint, GovernanceMock, Settings}

  setup :set_mox_global
  setup :verify_on_exit!

  @staging "https://mcp.ehos.test/staging"
  @protocol "2026-07-28"

  setup do
    settings = %Settings{
      governance: "https://ehos-governance.ehos-system.svc:4444",
      governance_ca: "unused",
      token_file: "unused",
      issuer: "https://ehos.test",
      request_state_key_file: "unused"
    }

    id = System.unique_integer([:positive])
    views = :"mcp_views_#{id}"
    credentials = :"mcp_credentials_#{id}"
    start_supervised!(Supervisor.child_spec({Cachex, [views, []]}, id: views))
    start_supervised!(Supervisor.child_spec({Cachex, [credentials, []]}, id: credentials))

    bandit =
      start_supervised!(
        {Bandit,
         plug: {Endpoint, settings: settings, views: views, credentials: credentials},
         ip: :loopback,
         port: 0}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    %{url: "http://127.0.0.1:#{port}"}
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
  end

  describe "the token" do
    test "without one, the role answers 401 naming the metadata of the address", c do
      conn = mcp(c, "/staging", nil, list_tools())

      assert conn.status == 401

      assert [challenge] = conn.headers["www-authenticate"]

      assert challenge =~
               ~s(resource_metadata="https://mcp.ehos.test/.well-known/oauth-protected-resource/staging")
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

    test "a token without the read scope is refused", c do
      token = token(%{"scope" => "ehos.mcp.write"})
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      assert mcp(c, "/staging", token, list_tools()).status == 403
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
  end

  defp get(c, path), do: Req.get!(c.url <> path, retry: false)

  defp mcp(c, path, token, body) do
    headers =
      [
        {"accept", "application/json, text/event-stream"},
        {"mcp-protocol-version", @protocol},
        {"mcp-method", body["method"]}
      ] ++
        for({name, value} <- [{"mcp-name", body["params"]["name"]}], value, do: {name, value}) ++
        authorization(token)

    Req.post!(c.url <> path, json: body, headers: headers, retry: false)
  end

  defp authorization(nil), do: []
  defp authorization({scheme, token}), do: [{"authorization", scheme <> token}]
  defp authorization(token), do: [{"authorization", "Bearer " <> token}]

  defp list_tools, do: request("tools/list", %{})

  defp call(name, arguments),
    do: request("tools/call", %{"name" => name, "arguments" => arguments})

  defp request(method, params) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => @protocol,
      "io.modelcontextprotocol/clientCapabilities" => %{}
    }

    %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => method,
      "params" => Map.put(params, "_meta", meta)
    }
  end

  # The answer as phantom_mcp streams it: one event, whose data is the JSON-RPC response.
  defp result(%Req.Response{body: "event: message\ndata: " <> data}),
    do: data |> String.trim() |> JSON.decode!() |> Map.fetch!("result")

  defp result(conn), do: conn.body["result"]

  defp text(conn) do
    assert conn.status == 200
    assert %{"content" => [%{"type" => "text", "text" => text}]} = result = result(conn)
    refute result["isError"]
    JSON.decode!(text)
  end

  defp tool_error(conn) do
    assert %{"isError" => true, "content" => [%{"text" => text}]} = result(conn)
    text
  end
end
