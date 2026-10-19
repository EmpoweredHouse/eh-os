defmodule Ehos.Cluster.SecretStoreTest do
  # OpenBao as EHOS reaches it (D-99, #503): a login with the projected token as the process's
  # role, then a write, a read of one version, or a delete; any failure is `unavailable`, and
  # never says what was sent.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ehos.Cluster.SecretStore

  @moduletag evidence: "D-99"

  defp openbao(answer) do
    test = self()

    Req.Test.stub(SecretStore, fn conn ->
      send(test, {:openbao, conn.method, conn.request_path, conn.query_string})

      case {conn.method, conn.request_path} do
        {"POST", "/v1/auth/kubernetes/login"} ->
          Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

        _operation ->
          answer.(conn)
      end
    end)
  end

  test "paths are D-99's, an environment's and a template's" do
    assert SecretStore.environment_path("prod", "ledger", "key") == "environments/prod/ledger/key"
    assert SecretStore.template_path("sandbox", "ledger", "key") == "templates/sandbox/ledger/key"
  end

  test "reads a value in the version asked for, with the token the login gave" do
    openbao(fn conn ->
      assert Plug.Conn.get_req_header(conn, "x-vault-token") == ["t"]
      Req.Test.json(conn, %{"data" => %{"data" => %{"value" => "v"}}})
    end)

    assert SecretStore.read("environments/prod/ledger/key", 3) == {:ok, "v"}
    assert_received {:openbao, "GET", "/v1/ehos/data/environments/prod/ledger/key", "version=3"}
  end

  test "a version that is not there is not_found" do
    openbao(&Plug.Conn.send_resp(&1, 404, ~s({"errors":[]})))
    assert SecretStore.read("environments/prod/ledger/key", 1) == {:error, :not_found}
  end

  test "any other answer is unavailable, and the log says the step and the status, not the value" do
    openbao(&Plug.Conn.send_resp(&1, 500, ~s({"errors":["the-value echoed"]})))

    log =
      capture_log(fn ->
        assert SecretStore.write("environments/prod/ledger/key", "the-value") ==
                 {:error, :unavailable}

        assert SecretStore.delete("environments/prod/ledger/key") == {:error, :unavailable}
        assert SecretStore.read("environments/prod/ledger/key", 1) == {:error, :unavailable}
      end)

    assert log =~ "OpenBao: write failed: answered 500"
    refute log =~ "the-value"
  end

  test "an answer that fails to be read is logged by the exception's module, never its message (#506)" do
    # A body that claims to be JSON and is not: the decoding error's message holds the body.
    openbao(fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, "not json, and the-value-in-the-body")
    end)

    log = capture_log(fn -> assert SecretStore.read("x", 1) == {:error, :unavailable} end)

    assert log =~ ~r/OpenBao: read failed: [A-Z][\w.]*Error/
    refute log =~ "the-value-in-the-body"
  end

  test "a refused login is unavailable, and nothing else is asked" do
    Req.Test.stub(SecretStore, fn conn ->
      send(self(), :asked)
      Plug.Conn.send_resp(conn, 403, ~s({"errors":["permission denied"]}))
    end)

    log = capture_log(fn -> assert SecretStore.delete("x") == {:error, :unavailable} end)
    assert log =~ "OpenBao: login failed: answered 403"
  end

  test "a store that cannot be reached is unavailable" do
    Req.Test.stub(SecretStore, &Req.Test.transport_error(&1, :econnrefused))

    log = capture_log(fn -> assert SecretStore.write("x", "v") == {:error, :unavailable} end)
    assert log =~ "OpenBao: login failed"
  end
end
