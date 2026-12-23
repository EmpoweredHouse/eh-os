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

    # The test names the read's answer in the subject token too; "echo" answers the body the
    # role sent as the view's entry.
    post "/internal/v1/ei/read" do
      ["Bearer the-role-token"] = get_req_header(conn, "authorization")
      {status, body} = read(conn.body_params["subjectToken"], conn.body_params)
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

    defp read("echo", body), do: {200, grant(entry: JSON.encode!(body))}
    defp read("ok", _body), do: {200, grant([])}
    defp read("other generation", _body), do: {200, grant(generation: "2")}
    defp read("dropped", _body), do: {200, grant(dropped: "[1]")}
    defp read("no address", _body), do: {200, grant(address: ~s("paper-mill.ehos.test"))}
    defp read("titled", _body), do: {200, grant(titles: ~s({"account":{"type":"string"}}))}
    defp read("bad titles", _body), do: {200, grant(titles: ~s({"account":"name"}))}
    defp read(subject, body), do: answer(subject, body)

    defp grant(overrides) do
      members =
        Keyword.merge(
          [
            recipient: @recipient,
            read: ~s("read-1"),
            address: ~s("https://paper-mill.production.ehos.test"),
            credential: ~s("the-credential"),
            jti: ~s("jti-1"),
            entry: ~s({"name":"plan_lines"}),
            dropped: ~s(["note"]),
            format: ~s("sha256:5d0b8f0c"),
            generation: "1"
          ],
          overrides
        )

      "{" <> Enum.map_join(members, ",", fn {name, value} -> ~s("#{name}":#{value}) end) <> "}"
    end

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
        "rendering" => {503, ~s({"error":"rendering","message":"m"})},
        "rows only" => {404, ~s({"error":"not_a_document","message":"m"})}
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

  test "asks to read a page of a view, and reads the read the governance plane allowed", c do
    asked = %{
      kind: :rows,
      environment: "production",
      application: "paper-mill",
      view: "plan_lines",
      first: true,
      since: "2026-12-21T02:00:04Z"
    }

    assert GovernanceImpl.read(c.settings, "ok", @fingerprint, asked) ==
             {:ok,
              %{
                recipient: %{
                  id: "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10",
                  name: "EI",
                  pseudonym_generation: 1
                },
                read: "read-1",
                address: "https://paper-mill.production.ehos.test",
                credential: "the-credential",
                jti: "jti-1",
                entry: %{"name" => "plan_lines"},
                dropped: ["note"],
                format: "sha256:5d0b8f0c",
                generation: 1,
                titles: %{}
              }}

    assert {:ok, %{entry: sent}} = GovernanceImpl.read(c.settings, "echo", @fingerprint, asked)

    assert sent == %{
             "subjectToken" => "echo",
             "keyFingerprint" => @fingerprint,
             "kind" => "rows",
             "environment" => "production",
             "application" => "paper-mill",
             "view" => "plan_lines",
             "first" => true,
             "since" => "2026-12-21T02:00:04Z"
           }

    later = %{asked | first: false, since: nil}
    assert {:ok, %{entry: sent}} = GovernanceImpl.read(c.settings, "echo", @fingerprint, later)
    assert {sent["first"], Map.has_key?(sent, "since")} == {false, false}
  end

  test "asks to read a page of documents, and reads the titles the read may show", c do
    asked = %{
      kind: :documents,
      environment: "production",
      application: "paper-mill",
      view: "products",
      first: true,
      since: nil
    }

    assert {:ok, %{entry: sent}} = GovernanceImpl.read(c.settings, "echo", @fingerprint, asked)
    assert {sent["kind"], Map.has_key?(sent, "since")} == {"documents", false}

    assert {:ok, %{titles: %{"account" => %{"type" => "string"}}}} =
             GovernanceImpl.read(c.settings, "titled", @fingerprint, asked)

    assert GovernanceImpl.read(c.settings, "rows only", @fingerprint, asked) ==
             {:error, :not_a_document}

    assert GovernanceImpl.read(c.settings, "bad titles", @fingerprint, asked) ==
             {:error, :unavailable}
  end

  test "reads each refusal of a read, and a read it cannot use as unavailable", c do
    asked = %{
      kind: :rows,
      environment: "production",
      application: "paper-mill",
      view: "plan_lines",
      first: true,
      since: nil
    }

    for {subject, refusal} <- [
          {"ended", :invalid_token},
          {"unknown", :not_exported},
          {"other key", :pseudonym_key_changed},
          {"busy", {:rate_limited, 7}},
          {"malformed", :invalid_request},
          {"broken", :unavailable},
          {"other generation", :unavailable},
          {"dropped", :unavailable},
          {"no address", :unavailable}
        ] do
      assert GovernanceImpl.read(c.settings, subject, @fingerprint, asked) == {:error, refusal},
             subject
    end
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
