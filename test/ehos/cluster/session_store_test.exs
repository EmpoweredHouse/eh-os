defmodule Ehos.Cluster.SessionStoreTest do
  # OpenBao's database engine and the operator's kept passwords as the operator reaches them
  # (D-116, D-167): each call's path and body, what each answer means, and no failure that says
  # what was sent.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.Cluster.SessionStoreImpl,
    behaviour: Ehos.Cluster.SessionStore,
    funs: [
      keep_password: 3,
      kept_password: 2,
      connected?: 2,
      connect: 3,
      put_role: 3,
      revoke: 2,
      delete_role: 2
    ]

  import ExUnit.CaptureLog

  alias Ehos.Cluster.{SecretStore, SecretStoreImpl, SecretStoreSettingsMock, SessionStore}

  @moduletag evidence: "D-167"

  setup do
    Ehos.SettingsStubs.real()
    Ehos.OpenBao.stub_openbao_settings()
    test = self()

    Req.Test.stub(SecretStore, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:openbao, conn.method, conn.request_path, body})
      # Read once: what an answer needs of the body is here.
      conn = Plug.Conn.assign(conn, :raw_body, body)

      case Process.get(:answer) do
        nil -> Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})
        answer -> answer.(conn)
      end
    end)

    {:ok, session} = SecretStoreImpl.session(plug: {Req.Test, SecretStore})
    assert_received {:openbao, "POST", "/v1/auth/kubernetes/login", _body}
    %{session: session}
  end

  # The stub runs in the test's process, so the answer to the next requests is set here.
  defp answer(fun), do: Process.put(:answer, fun)

  defp json(status, body),
    do: fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(status, Jason.encode!(body))
    end

  test "is on where OpenBao is configured, and off where it is not" do
    assert SessionStore.enabled?()

    Hammox.stub(SecretStoreSettingsMock, :openbao, fn -> nil end)
    refute SessionStore.enabled?()
  end

  test "keeps a password where none is kept, and returns what OpenBao kept", %{session: session} do
    {:ok, kept} = Agent.start_link(fn -> nil end)

    answer(fn conn ->
      case {conn.method, Agent.get(kept, & &1)} do
        {"GET", nil} ->
          json(404, %{"errors" => []}).(conn)

        {"GET", password} ->
          json(200, %{"data" => %{"data" => %{"password" => password}}}).(conn)

        {"POST", nil} ->
          password = Jason.decode!(conn.assigns.raw_body)["data"]["password"]
          Agent.update(kept, fn _ -> password end)
          json(200, %{"data" => %{"version" => 1}}).(conn)
      end
    end)

    assert keep_password(session, "shared", "new") == {:ok, "new"}

    path = "/v1/ehos-operator/data/instances/shared/sessions"
    assert_received {:openbao, "GET", ^path, ""}
    assert_received {:openbao, "POST", ^path, body}
    assert Jason.decode!(body) == %{"options" => %{"cas" => 0}, "data" => %{"password" => "new"}}
    assert_received {:openbao, "GET", ^path, ""}
  end

  test "a password kept already is returned, and nothing is written", %{session: session} do
    answer(json(200, %{"data" => %{"data" => %{"password" => "earlier"}}}))

    assert keep_password(session, "shared", "new") == {:ok, "earlier"}
    refute_received {:openbao, "POST", _path, _body}
  end

  test "a write another pass made first is read back, though this one was refused", %{
    session: session
  } do
    {:ok, reads} = Agent.start_link(fn -> 0 end)

    answer(fn conn ->
      case conn.method do
        "POST" ->
          json(403, %{"errors" => ["permission denied"]}).(conn)

        "GET" ->
          if Agent.get_and_update(reads, &{&1, &1 + 1}) == 0,
            do: json(404, %{"errors" => []}).(conn),
            else: json(200, %{"data" => %{"data" => %{"password" => "theirs"}}}).(conn)
      end
    end)

    assert keep_password(session, "shared", "mine") == {:ok, "theirs"}
  end

  test "a store OpenBao does not let the operator read is refused, and nothing is written", %{
    session: session
  } do
    answer(json(403, %{"errors" => ["permission denied"]}))

    assert keep_password(session, "shared", "new") == {:error, :refused}
    refute_received {:openbao, "POST", _path, _body}
  end

  # #1181's port review: an operator that may read but not create there is refused, so its pass
  # leaves the password to the Secret rather than waiting for an OpenBao that answers.
  test "a write refused, and nothing kept by another pass, is refused", %{session: session} do
    answer(fn conn ->
      case conn.method do
        "POST" -> json(403, %{"errors" => ["permission denied"]}).(conn)
        "GET" -> json(404, %{"errors" => []}).(conn)
      end
    end)

    assert keep_password(session, "shared", "mine") == {:error, :refused}
  end

  test "a password not kept is not_found", %{session: session} do
    answer(json(404, %{"errors" => []}))
    assert kept_password(session, "shared") == {:error, :not_found}
  end

  test "a connection is there or not, by its settings", %{session: session} do
    answer(json(200, %{"data" => %{"plugin_name" => "postgresql-database-plugin"}}))
    assert connected?(session, "shared") == {:ok, true}
    assert_received {:openbao, "GET", "/v1/database/config/shared", ""}

    answer(json(404, %{"errors" => []}))
    assert connected?(session, "shared") == {:ok, false}
  end

  test "writes a connection, a role, and removes them, revoking a role's credentials without waiting",
       %{
         session: session
       } do
    answer(&Plug.Conn.send_resp(&1, 204, ""))

    assert connect(session, "shared", %{"username" => "ehos_sessions"}) == :ok
    assert_received {:openbao, "POST", "/v1/database/config/shared", _body}

    assert put_role(session, "ehos_x_read", %{"db_name" => "shared"}) == :ok
    assert_received {:openbao, "POST", "/v1/database/roles/ehos_x_read", _body}

    assert delete_role(session, "ehos_x_read") == :ok
    assert_received {:openbao, "DELETE", "/v1/database/roles/ehos_x_read", ""}

    assert revoke(session, "ehos_x_read") == :ok

    assert_received {:openbao, "POST", "/v1/sys/leases/revoke-prefix/database/creds/ehos_x_read/",
                     body}

    assert Jason.decode!(body) == %{"sync" => false}
  end

  test "a connection OpenBao cannot make is not_connected, and a 403 anywhere is refused", %{
    session: session
  } do
    answer(json(400, %{"errors" => ["error verifying connection"]}))
    assert connect(session, "shared", %{}) == {:error, :not_connected}

    answer(json(403, %{"errors" => ["permission denied"]}))
    assert connect(session, "shared", %{}) == {:error, :refused}
    assert delete_role(session, "ehos_x_read") == {:error, :refused}
    assert connected?(session, "shared") == {:error, :refused}
  end

  test "a revocation OpenBao takes to do later succeeds", %{session: session} do
    answer(fn conn -> Plug.Conn.send_resp(conn, 202, "") end)
    assert revoke(session, "ehos_x_read") == :ok
  end

  test "a revocation OpenBao cannot do is unavailable, and the log says OpenBao's reason", %{
    session: session
  } do
    answer(json(400, %{"errors" => ["failed to revoke \"database/creds/ehos_x_read/a1\""]}))

    log = capture_log(fn -> assert revoke(session, "ehos_x_read") == {:error, :unavailable} end)

    assert log =~
             ~s|revoking a role's credentials (ehos_x_read) failed: failed to revoke "database/creds/ehos_x_read/a1"|
  end

  test "removing a role that is not there succeeds", %{session: session} do
    answer(json(404, %{"errors" => []}))
    assert delete_role(session, "ehos_x_read") == :ok
  end

  test "any other answer is unavailable, and the log says the step and the status, not the password",
       %{session: session} do
    answer(json(500, %{"errors" => ["the-password echoed"]}))

    log =
      capture_log(fn ->
        assert keep_password(session, "shared", "the-password") ==
                 {:error, :unavailable}

        assert connect(session, "shared", %{"password" => "the-password"}) ==
                 {:error, :unavailable}

        assert revoke(session, "ehos_x_read") == {:error, :unavailable}
      end)

    assert log =~ "OpenBao: reading a kept password failed: answered 500"
    assert log =~ "OpenBao: writing a connection failed: answered 500"
    assert log =~ "OpenBao: revoking a role's credentials failed: answered 500"
    refute log =~ "the-password"
  end
end
