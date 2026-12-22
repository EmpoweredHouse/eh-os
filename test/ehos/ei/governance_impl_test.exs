defmodule Ehos.Ei.GovernanceImplTest do
  # The role's call over HTTPS to an internal listener of the test's own, certified by a CA the role
  # is given, with the role's token read from its file at each call.
  use ExUnit.Case, async: true

  alias Ehos.Ei.{GovernanceImpl, Settings}

  @moduletag :tmp_dir

  @fingerprint String.duplicate("ab", 32)

  defmodule Listener do
    @moduledoc false
    use Plug.Router

    plug :match
    plug Plug.Parsers, parsers: [:json], json_decoder: JSON
    plug :dispatch

    # The test names the answer in the subject token; "echo" answers the body the role sent.
    post "/internal/v1/ei/catalog" do
      ["Bearer the-role-token"] = get_req_header(conn, "authorization")
      subject = conn.body_params["subjectToken"]
      # "slow" holds its connection longer than a call waits for one.
      if subject == "slow", do: Process.sleep(1_500)
      {status, body} = answer(subject, conn.body_params)
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    # The domain feed's calls answer as the catalog's; "echo" names the call it reached.
    post "/internal/v1/ei/:call" do
      ["Bearer the-role-token"] = get_req_header(conn, "authorization")
      subject = conn.body_params["subjectToken"]
      {status, body} = answer(subject, Map.put(conn.body_params, "call", call))
      conn |> put_resp_content_type("application/json") |> send_resp(status, body)
    end

    @recipient ~s({"id":"0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10","name":"EI","pseudonymGeneration":1})
    @bound Ehos.Ei.max_answer_bytes()

    defp answer("echo", body),
      do: {200, ~s({"recipient":#{@recipient},"answer":#{JSON.encode!(body)}})}

    defp answer(subject, _body), do: Map.fetch!(answers(), subject)

    defp answers do
      %{
        "ok" => {200, ~s({"recipient":#{@recipient},"answer":{"applications":[]}})},
        "no recipient" => {200, ~s({"recipient":{"id":"x"},"answer":{}})},
        "ended" => {401, ~s({"error":"invalid_token","message":"m"})},
        "unknown" => {404, ~s({"error":"not_exported","message":"m"})},
        "other key" => {409, ~s({"error":"pseudonym_key_changed","message":"m"})},
        "busy" => {429, ~s({"error":"rate_limited","message":"m","retryAfter":7})},
        "busy, no wait" => {429, ~s({"error":"rate_limited","message":"m"})},
        "malformed" => {400, ~s({"error":"invalid_request","message":"m"})},
        "broken" => {500, "oops"},
        "text" => {200, "not json"},
        "slow" => {401, ~s({"error":"invalid_token","message":"m"})},
        "within" => {200, answer_of(@bound)},
        "large" => {200, answer_of(@bound + 70_000)},
        "gone item" => {409, ~s({"error":"unknown_item","message":"m"})},
        "none yet" => {404, ~s({"error":"no_document","message":"m"})},
        "rendering" => {503, ~s({"error":"rendering","message":"m"})}
      }
    end

    defp answer_of(bytes),
      do: ~s({"recipient":#{@recipient},"answer":{"a":"#{String.duplicate("a", bytes)}"}})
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
      pseudonym_key_file: "unused",
      cursor_key_file: "unused"
    }

    start_supervised!(Ehos.Ei.governance_pool(settings))
    %{settings: settings}
  end

  test "sends the recipient's token and the key's fingerprint, and reads the catalog with its recipient",
       c do
    recipient = %{id: "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10", name: "EI", pseudonym_generation: 1}

    assert GovernanceImpl.catalog(c.settings, "ok", @fingerprint, :all) ==
             {:ok, recipient, %{"applications" => []}}

    assert GovernanceImpl.catalog(c.settings, "echo", @fingerprint, :all) ==
             {:ok, recipient, %{"subjectToken" => "echo", "keyFingerprint" => @fingerprint}}
  end

  test "names the environment and the application of one application's export", c do
    assert {:ok, _recipient, sent} =
             GovernanceImpl.catalog(c.settings, "echo", @fingerprint, {"production", "planning"})

    assert sent == %{
             "subjectToken" => "echo",
             "keyFingerprint" => @fingerprint,
             "environment" => "production",
             "application" => "planning"
           }
  end

  test "reads each refusal of the governance plane", c do
    for {subject, refusal} <- [
          {"ended", :invalid_token},
          {"unknown", :not_exported},
          {"other key", :pseudonym_key_changed},
          {"busy", {:rate_limited, 7}},
          {"busy, no wait", {:rate_limited, 1}},
          {"malformed", :invalid_request},
          {"broken", :unavailable},
          {"text", :unavailable},
          {"no recipient", :unavailable}
        ] do
      assert GovernanceImpl.catalog(c.settings, subject, @fingerprint, :all) ==
               {:error, refusal},
             subject
    end
  end

  test "sends the feed's application, environment, after and limit, and the current's", c do
    scope = {"production", "planning"}
    item = "production/planning/3b1f2c4d-8e9a-4b7c-9d0e-1f2a3b4c5d6e"
    named = %{"environment" => "production", "application" => "planning"}
    sent = Map.merge(named, %{"subjectToken" => "echo", "keyFingerprint" => @fingerprint})

    assert {:ok, _recipient, feed} =
             GovernanceImpl.feed(c.settings, "echo", @fingerprint, scope, item, 7)

    assert feed == Map.merge(sent, %{"call" => "feed", "after" => item, "limit" => 7})

    assert {:ok, _recipient, current} =
             GovernanceImpl.current(c.settings, "echo", @fingerprint, scope)

    assert current == Map.put(sent, "call", "current")
  end

  test "reads the refusals of the feed and of the whole description", c do
    scope = {"production", "planning"}

    for {subject, refusal} <- [
          {"gone item", :unknown_item},
          {"unknown", :not_exported},
          {"busy", {:rate_limited, 7}},
          {"broken", :unavailable}
        ] do
      assert GovernanceImpl.feed(c.settings, subject, @fingerprint, scope, nil, 10) ==
               {:error, refusal},
             subject
    end

    for {subject, refusal} <- [
          {"none yet", :no_document},
          {"rendering", :rendering},
          {"ended", :invalid_token}
        ] do
      assert GovernanceImpl.current(c.settings, subject, @fingerprint, scope) == {:error, refusal},
             subject
    end
  end

  test "reads an answer as large as the role sends, and no more", c do
    assert {:ok, _recipient, %{"a" => _within}} =
             GovernanceImpl.catalog(c.settings, "within", @fingerprint, :all)

    assert GovernanceImpl.catalog(c.settings, "large", @fingerprint, :all) ==
             {:error, :unavailable}
  end

  test "answers :unavailable when every connection of the pool is busy", c do
    answers =
      1..9
      |> Enum.map(fn _call ->
        Task.async(fn -> GovernanceImpl.catalog(c.settings, "slow", @fingerprint, :all) end)
      end)
      |> Task.await_many(5_000)

    assert Enum.frequencies(answers) == %{
             {:error, :invalid_token} => 8,
             {:error, :unavailable} => 1
           }
  end

  test "answers :unavailable when the listener is not there, or the role's token does not read",
       c do
    assert GovernanceImpl.catalog(
             %{c.settings | governance: "https://localhost:1"},
             "ok",
             @fingerprint,
             :all
           ) == {:error, :unavailable}

    assert GovernanceImpl.catalog(
             %{c.settings | token_file: Path.join(c.tmp_dir, "missing")},
             "ok",
             @fingerprint,
             :all
           ) == {:error, :unavailable}
  end
end
