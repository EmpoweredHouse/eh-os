defmodule Ehos.Cluster.SecretStoreTest do
  # OpenBao as EHOS reaches it (D-99, #503): a login with the projected token as the process's
  # role, then a write, a read of one version, or a delete; any failure is `unavailable`, and
  # never says what was sent.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Cluster.SecretStoreImpl,
    behaviour: Ehos.Cluster.SecretStore,
    funs: [write: 3, read: 3, delete: 2]

  import ExUnit.CaptureLog

  alias Ehos.Cluster.{SecretStore, SecretStoreImpl}

  setup do
    Ehos.SettingsStubs.real()
    Ehos.OpenBao.stub_openbao_settings()
  end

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

    assert one_read("environments/prod/ledger/key", 3) == {:ok, "v"}
    assert_received {:openbao, "GET", "/v1/ehos/data/environments/prod/ledger/key", "version=3"}
  end

  test "logs in as its role with the mounted token, trimmed" do
    test = self()

    Req.Test.stub(SecretStore, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:login, conn.method, conn.request_path, Jason.decode!(body)})
      Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})
    end)

    assert {:ok, _session} = logged_in()

    assert_received {:login, "POST", "/v1/auth/kubernetes/login",
                     %{"role" => "ehos-governance", "jwt" => "test-jwt"}}
  end

  test "writes a value as a new version of KV v2's data, and answers its number" do
    test = self()

    openbao(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:written, Jason.decode!(body)})
      Req.Test.json(conn, %{"data" => %{"version" => 4}})
    end)

    assert one_write("environments/prod/ledger/key", "v") == {:ok, 4}
    assert_received {:openbao, "POST", "/v1/ehos/data/environments/prod/ledger/key", ""}
    assert_received {:written, %{"data" => %{"value" => "v"}}}
  end

  # D-99: the metadata, so every version goes; one already gone is deleted too.
  test "deletes every version of a path, and what is not there" do
    for status <- [204, 404] do
      openbao(&Plug.Conn.send_resp(&1, status, ""))
      assert one_delete("environments/prod/ledger/key") == :ok
      assert_received {:openbao, "DELETE", "/v1/ehos/metadata/environments/prod/ledger/key", ""}
    end
  end

  test "takes no option that lifts a bound" do
    assert_raise ArgumentError, fn -> SecretStoreImpl.session(receive_timeout: 60_000) end
    assert_raise ArgumentError, fn -> SecretStoreImpl.session(connect_options: [timeout: 1]) end
  end

  test "a version that is not there is not_found" do
    openbao(&Plug.Conn.send_resp(&1, 404, ~s({"errors":[]})))
    assert one_read("environments/prod/ledger/key", 1) == {:error, :not_found}
  end

  test "any other answer is unavailable, and the log says the step and the status, not the value" do
    openbao(&Plug.Conn.send_resp(&1, 500, ~s({"errors":["the-value echoed"]})))

    log =
      capture_log(fn ->
        assert one_write("environments/prod/ledger/key", "the-value") ==
                 {:error, :unavailable}

        assert one_delete("environments/prod/ledger/key") == {:error, :unavailable}
        assert one_read("environments/prod/ledger/key", 1) == {:error, :unavailable}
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

    log = capture_log(fn -> assert one_read("x", 1) == {:error, :unavailable} end)

    assert log =~ ~r/OpenBao: read failed: [A-Z][\w.]*Error/
    refute log =~ "the-value-in-the-body"
  end

  test "a refused login is unavailable, and nothing else is asked" do
    Req.Test.stub(SecretStore, fn conn ->
      send(self(), :asked)
      Plug.Conn.send_resp(conn, 403, ~s({"errors":["permission denied"]}))
    end)

    log = capture_log(fn -> assert one_delete("x") == {:error, :unavailable} end)
    assert log =~ "OpenBao: login failed: answered 403"
    assert_received :asked
    refute_received :asked
  end

  # #1334: the login's body holds the service account's token, and each later request
  # x-vault-token, which Req keeps on a redirect to another host.
  test "a redirect is not followed, at the login or after it, so no token goes to another host" do
    test = self()

    Req.Test.stub(SecretStore, fn conn ->
      send(test, {:asked, conn.host, conn.request_path})

      conn
      |> Plug.Conn.put_resp_header(
        "location",
        "https://elsewhere.example/v1/auth/kubernetes/login"
      )
      |> Plug.Conn.send_resp(307, "")
    end)

    log = capture_log(fn -> assert one_write("x", "v") == {:error, :unavailable} end)
    assert log =~ "OpenBao: login failed: answered 307"
    assert_received {:asked, _host, "/v1/auth/kubernetes/login"}
    refute_received {:asked, _host, _path}

    openbao(fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://elsewhere.example" <> conn.request_path)
      |> Plug.Conn.send_resp(308, "")
    end)

    log = capture_log(fn -> assert one_read("x", 1) == {:error, :unavailable} end)
    assert log =~ "OpenBao: read failed: answered 308"
    assert_received {:openbao, "POST", "/v1/auth/kubernetes/login", _query}
    assert_received {:openbao, "GET", _path, _query}
    refute_received {:openbao, _method, _path, _query}
  end

  test "a store that cannot be reached is unavailable" do
    Req.Test.stub(SecretStore, &Req.Test.transport_error(&1, :econnrefused))

    log = capture_log(fn -> assert one_write("x", "v") == {:error, :unavailable} end)
    assert log =~ "OpenBao: login failed"
  end

  # One operation in a session of its own, logged in through Req.Test's stand-in for OpenBao.
  defp one_write(path, value),
    do: with({:ok, session} <- logged_in(), do: write(session, path, value))

  defp one_read(path, version),
    do: with({:ok, session} <- logged_in(), do: read(session, path, version))

  defp one_delete(path), do: with({:ok, session} <- logged_in(), do: delete(session, path))

  defp logged_in, do: SecretStoreImpl.session(plug: {Req.Test, SecretStore})
end
