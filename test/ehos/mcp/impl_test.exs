defmodule Ehos.Mcp.ImplTest do
  # The role's calls over HTTPS: to an internal listener and an application of the test's own,
  # certified by a CA the role is given, with the role's token read from its file at each call.
  use ExUnit.Case, async: true

  alias Ehos.Mcp.{ApplicationsImpl, GovernanceImpl, Settings}

  @moduletag :tmp_dir

  defmodule Listener do
    alias Ehos.SignIn.AssistantExchange

    @moduledoc false
    use Plug.Router

    plug :match
    plug Plug.Parsers, parsers: [:json], json_decoder: JSON
    plug :dispatch

    # The test names the answer in the subject token.
    post "/internal/v1/assistants/:call" do
      ["Bearer the-role-token"] = get_req_header(conn, "authorization")
      subject = conn.body_params["subject_token"]
      # "slow" holds its connection longer than a call waits for one.
      if subject == "slow", do: Process.sleep(1_500)
      {status, body} = Map.fetch!(answers(), {call, subject})
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    get "/api/queries/:capability" do
      ["Bearer the-credential"] = get_req_header(conn, "authorization")

      case capability do
        "billing.open_invoices" ->
          answer = JSON.encode!(%{"query" => conn.query_string})
          conn |> put_resp_content_type("application/json") |> send_resp(200, answer)

        "billing.forbidden" ->
          send_resp(conn, 403, ~s({"error":"forbidden"}))

        "billing.large" ->
          send_resp(conn, 200, JSON.encode!(%{"a" => String.duplicate("a", 262_144)}))

        "billing.large_refusal" ->
          send_resp(conn, 422, JSON.encode!(%{"a" => String.duplicate("a", 262_144)}))

        "billing.within" ->
          send_resp(conn, 200, JSON.encode!(%{"a" => String.duplicate("a", 262_000)}))

        "billing.text" ->
          send_resp(conn, 200, "not json")
      end
    end

    # The request as the application read it: its route, its key and its body.
    post "/api/:route/:capability" do
      ["Bearer the-credential"] = get_req_header(conn, "authorization")
      ["application/json" <> _charset] = get_req_header(conn, "content-type")

      answer =
        JSON.encode!(%{
          "route" => route,
          "capability" => capability,
          "key" => get_req_header(conn, "idempotency-key"),
          "body" => conn.body_params
        })

      conn |> put_resp_content_type("application/json") |> send_resp(200, answer)
    end

    defp view_of(bytes),
      do:
        JSON.encode!(%{
          "environment" => "staging",
          "applications" => [%{"assistant" => String.duplicate("a", bytes)}]
        })

    defp answers do
      %{
        {"view", "ok"} => {200, ~s({"environment":"staging","applications":[]})},
        {"view", "ended"} => {400, ~s({"error":"invalid_grant"})},
        {"view", "production"} => {400, ~s({"error":"invalid_target"})},
        {"view", "broken"} => {500, "oops"},
        {"view", "slow"} => {400, ~s({"error":"invalid_grant"})},
        {"view", "large"} => {200, view_of(AssistantExchange.max_view_bytes() + 70_000)},
        {"view", "within"} => {200, view_of(AssistantExchange.max_view_bytes())},
        {"view", "too large"} => {400, ~s({"error":"view_too_large"})},
        {"exchange", "ok"} =>
          {200,
           ~s({"access_token":"c","issued_token_type":"x","token_type":"Bearer","expires_in":600})},
        {"exchange", "nothing"} => {400, ~s({"error":"invalid_request"})},
        {"exchange", "ended"} => {400, ~s({"error":"invalid_grant"})}
      }
    end
  end

  setup %{tmp_dir: dir} = c do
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
         plug: Listener,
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

    token = Path.join(dir, "token")
    File.write!(token, "the-role-token\n")

    settings = %Settings{
      governance: "https://localhost:#{port}",
      governance_ca: ca,
      token_file: token,
      issuer: "https://ehos.test",
      request_state_key_file: "unused",
      applications_ca: ca
    }

    start_supervised!(Ehos.Mcp.governance_pool(settings))
    start_supervised!(Ehos.Mcp.applications_pool(settings, Map.get(c, :pool_idle, 5_000)))
    %{address: "https://localhost:#{port}", settings: settings}
  end

  test "reads the person's view, and each refusal", c do
    assert GovernanceImpl.view(c.settings, "ok") ==
             {:ok, %{"environment" => "staging", "applications" => []}}

    assert GovernanceImpl.view(c.settings, "ended") == {:error, :invalid_grant}
    assert GovernanceImpl.view(c.settings, "production") == {:error, :invalid_target}
    assert GovernanceImpl.view(c.settings, "broken") == {:error, :unavailable}
  end

  test "reads a view as large as EHOS answers, and no more", c do
    assert {:ok, %{"applications" => [_within]}} = GovernanceImpl.view(c.settings, "within")
    assert GovernanceImpl.view(c.settings, "large") == {:error, :unavailable}
    assert GovernanceImpl.view(c.settings, "too large") == {:error, :view_too_large}
  end

  test "exchanges a token for a credential, and reads each refusal", c do
    assert GovernanceImpl.exchange(c.settings, "ok", "https://billing.staging.ehos.test") ==
             {:ok, %{token: "c", expires_in: 600}}

    assert GovernanceImpl.exchange(c.settings, "nothing", "a") == {:error, :refused}
    assert GovernanceImpl.exchange(c.settings, "ended", "a") == {:error, :invalid_grant}
  end

  test "answers :unavailable when every connection of the pool is busy", c do
    answers =
      1..9
      |> Enum.map(fn _call -> Task.async(fn -> GovernanceImpl.view(c.settings, "slow") end) end)
      |> Task.await_many(5_000)

    assert Enum.frequencies(answers) == %{
             {:error, :invalid_grant} => 8,
             {:error, :unavailable} => 1
           }
  end

  test "answers :unavailable when the listener is not there", c do
    assert GovernanceImpl.view(%{c.settings | governance: "https://localhost:1"}, "ok") ==
             {:error, :unavailable}
  end

  # D-229: every pod reaches Traefik as one address, held to 64 connections, so the pool to an
  # application closes once it is unused rather than keep its connections for good.
  @tag pool_idle: 200
  test "closes the connections to an application once they are unused", c do
    test = self()
    ref = make_ref()

    :telemetry.attach(
      ref,
      [:finch, :pool_max_idle_time_exceeded],
      fn _event, _measurements, meta, _config -> send(test, {:closed, meta.host, meta.port}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(ref) end)

    assert {:ok, 403, _refused} =
             ApplicationsImpl.query(
               c.settings,
               c.address,
               "billing.forbidden",
               [],
               "the-credential"
             )

    %URI{host: host, port: port} = URI.parse(c.address)
    assert_receive {:closed, ^host, ^port}, 2_000
  end

  test "runs a query with its arguments in the query string and the credential", c do
    pairs = [{"customer_id", "c-7"}, {"status", "sent"}, {"status", "late"}]

    assert ApplicationsImpl.query(
             c.settings,
             c.address,
             "billing.open_invoices",
             pairs,
             "the-credential"
           ) ==
             {:ok, 200, %{"query" => "customer_id=c-7&status=sent&status=late"}}

    assert ApplicationsImpl.query(
             c.settings,
             c.address,
             "billing.forbidden",
             [],
             "the-credential"
           ) ==
             {:ok, 403, %{"error" => "forbidden"}}
  end

  test "does not read an answer past 256 KiB, nor one that is not JSON", c do
    assert {:ok, 200, %{"a" => _within}} =
             ApplicationsImpl.query(c.settings, c.address, "billing.within", [], "the-credential")

    assert ApplicationsImpl.query(c.settings, c.address, "billing.large", [], "the-credential") ==
             {:error, :too_large}

    assert ApplicationsImpl.query(
             c.settings,
             c.address,
             "billing.large_refusal",
             [],
             "the-credential"
           ) ==
             {:ok, 422, %{"error" => "an answer larger than 256 KiB"}}

    assert ApplicationsImpl.query(c.settings, c.address, "billing.text", [], "the-credential") ==
             {:error, :unavailable}
  end

  test "sends a command with its idempotency key, and a recording, as JSON with the credential",
       c do
    assert ApplicationsImpl.command(
             c.settings,
             c.address,
             :command,
             "billing.issue_invoice",
             %{"customer_id" => "c-7"},
             "invoice-c-7-1",
             "the-credential"
           ) ==
             {:ok, 200,
              %{
                "route" => "commands",
                "capability" => "billing.issue_invoice",
                "key" => ["invoice-c-7-1"],
                "body" => %{"customer_id" => "c-7"}
              }}

    assert ApplicationsImpl.command(
             c.settings,
             c.address,
             :record,
             "billing.payment_noted",
             %{"amount" => 5},
             nil,
             "the-credential"
           ) ==
             {:ok, 200,
              %{
                "route" => "records",
                "capability" => "billing.payment_noted",
                "key" => [],
                "body" => %{"amount" => 5}
              }}
  end
end
