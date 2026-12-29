defmodule Ehos.Ei.ApplicationsImplTest do
  # The role's call over HTTPS to an application of the test's own, certified by a CA the role's
  # settings name as the applications' (`applicationsCa`).
  use ExUnit.Case, async: true

  alias Ehos.Ei.{ApplicationsImpl, Settings}

  @moduletag :tmp_dir

  defmodule ExportQuery do
    @moduledoc false
    use Plug.Router

    plug :match
    plug :dispatch

    # The test names the answer in the credential; "echo" answers what the role sent.
    get "/api/queries/ehos_export" do
      "Bearer " <> credential = conn |> get_req_header("authorization") |> hd()
      # A page waits up to 2 seconds for a writer before it answers.
      if credential == "slow", do: Process.sleep(2_100)
      {status, body} = answer(credential, conn)
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    @bound 2 * 1_048_576

    defp answer("echo", conn) do
      sent = %{
        "query" => conn |> fetch_query_params() |> Map.fetch!(:query_params),
        "connection" => get_req_header(conn, "connection")
      }

      {200, JSON.encode!(sent)}
    end

    defp answer("slow", _conn), do: {200, ~s({"rows":[]})}
    defp answer("busy", _conn), do: {503, ~s({"error":"not_ready","state":"busy"})}
    defp answer("full pool", _conn), do: {500, ~s({"errors":{"detail":"Internal Server Error"}})}
    defp answer("text", _conn), do: {200, "not json"}
    defp answer("within", _conn), do: {200, ~s({"a":"#{String.duplicate("a", @bound - 8)}"})}
    defp answer("large", _conn), do: {200, ~s({"a":"#{String.duplicate("a", @bound)}"})}
    defp answer("large refusal", _conn), do: {403, ~s({"a":"#{String.duplicate("a", @bound)}"})}
  end

  setup %{tmp_dir: dir} do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, ~c"localhost"}]}

    data =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}, extensions: [san]]
        },
        client_chain: %{
          root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
          peer: [digest: :sha256, key: {:namedCurve, :secp256r1}]
        }
      })

    server = data[:server_config]

    bandit =
      start_supervised!(
        {Bandit,
         plug: ExportQuery,
         scheme: :https,
         ip: :loopback,
         port: 0,
         thousand_island_options: [transport_options: [cert: server[:cert], key: server[:key]]]}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    ca = Path.join(dir, "ca.crt")

    File.write!(
      ca,
      :public_key.pem_encode(
        for der <- data[:client_config][:cacerts], do: {:Certificate, der, :not_encrypted}
      )
    )

    settings = %Settings{
      governance: "https://localhost:1",
      governance_ca: "unused",
      token_file: "unused",
      issuer: "https://ehos.test",
      pseudonym_key_file: "unused",
      cursor_key_file: "unused",
      applications_ca: ca
    }

    %{settings: settings, address: "https://localhost:#{port}"}
  end

  describe "with the applications' CA" do
    setup c do
      start_supervised!(Ehos.Ei.applications_pool(c.settings))
      :ok
    end

    test "runs the export query with the pairs and the credential, and keeps no connection open",
         c do
      pairs = [{"view", "plan_lines"}, {"kind", "rows"}, {"limit", "500"}, {"since", "a+b"}]

      assert {:ok, 200, text} = ApplicationsImpl.export(c.address, pairs, "echo")

      assert Jason.decode!(text) == %{
               "query" => %{
                 "view" => "plan_lines",
                 "kind" => "rows",
                 "limit" => "500",
                 "since" => "a+b"
               },
               "connection" => ["close"]
             }
    end

    test "reads a page that waits for a writer before it answers", c do
      assert ApplicationsImpl.export(c.address, [], "slow") == {:ok, 200, ~s({"rows":[]})}
    end

    test "answers the application's refusals with their status", c do
      assert ApplicationsImpl.export(c.address, [], "busy") ==
               {:ok, 503, ~s({"error":"not_ready","state":"busy"})}

      assert ApplicationsImpl.export(c.address, [], "full pool") ==
               {:ok, 500, ~s({"errors":{"detail":"Internal Server Error"}})}
    end

    test "reads an answer of 2 MiB, and no more", c do
      assert {:ok, 200, within} = ApplicationsImpl.export(c.address, [], "within")
      assert byte_size(within) == 2 * 1_048_576
      assert ApplicationsImpl.export(c.address, [], "large") == {:error, :too_large}
      assert ApplicationsImpl.export(c.address, [], "large refusal") == {:ok, 403, "{}"}
    end

    test "answers a text that is not JSON as it came, and :unavailable for an application that is not there",
         c do
      assert ApplicationsImpl.export(c.address, [], "text") == {:ok, 200, "not json"}
      assert ApplicationsImpl.export("https://localhost:1", [], "echo") == {:error, :unavailable}
    end
  end

  test "does not trust an application that only the applications' CA certifies when the settings name no CA",
       c do
    start_supervised!(Ehos.Ei.applications_pool(%{c.settings | applications_ca: nil}))
    assert ApplicationsImpl.export(c.address, [], "echo") == {:error, :unavailable}
  end
end
