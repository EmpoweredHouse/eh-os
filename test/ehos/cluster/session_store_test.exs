defmodule Ehos.Cluster.SessionStoreTest do
  # OpenBao's database engine and the operator's kept passwords as the operator reaches them
  # (D-116, D-159): each call's path and body, what each answer means, and no failure that says
  # what was sent.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ehos.Cluster.{SecretStore, SessionStore}

  @moduletag evidence: "D-159"

  setup do
    test = self()

    Req.Test.stub(SecretStore, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:openbao, conn.method, conn.request_path, body})

      case Process.get(:answer) do
        nil -> Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})
        answer -> answer.(conn)
      end
    end)

    {:ok, session} = SecretStore.session()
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

  test "is on where OpenBao is configured" do
    assert SessionStore.enabled?()
  end

  test "keeps a password only where none is kept, and returns the one kept", %{session: session} do
    answer(fn conn ->
      case conn.method do
        "POST" -> json(200, %{"data" => %{"version" => 1}}).(conn)
        "GET" -> json(200, %{"data" => %{"data" => %{"password" => "kept"}}}).(conn)
      end
    end)

    assert SessionStore.keep_password(session, "shared", "new") == {:ok, "kept"}

    assert_received {:openbao, "POST", "/v1/ehos-operator/data/instances/shared/sessions", body}
    assert Jason.decode!(body) == %{"options" => %{"cas" => 0}, "data" => %{"password" => "new"}}
    assert_received {:openbao, "GET", "/v1/ehos-operator/data/instances/shared/sessions", ""}
  end

  test "a password kept already is returned when the check-and-set refuses", %{session: session} do
    answer(fn conn ->
      case conn.method do
        "POST" -> json(400, %{"errors" => ["check-and-set parameter did not match"]}).(conn)
        "GET" -> json(200, %{"data" => %{"data" => %{"password" => "earlier"}}}).(conn)
      end
    end)

    assert SessionStore.keep_password(session, "shared", "new") == {:ok, "earlier"}
  end

  test "a password not kept is not_found", %{session: session} do
    answer(json(404, %{"errors" => []}))
    assert SessionStore.kept_password(session, "shared") == {:error, :not_found}
  end

  test "a connection is there or not, by its settings", %{session: session} do
    answer(json(200, %{"data" => %{"plugin_name" => "postgresql-database-plugin"}}))
    assert SessionStore.connected?(session, "shared") == {:ok, true}
    assert_received {:openbao, "GET", "/v1/database/config/shared", ""}

    answer(json(404, %{"errors" => []}))
    assert SessionStore.connected?(session, "shared") == {:ok, false}
  end

  test "writes a connection, a role, and removes them, revoking a role's credentials in sync", %{
    session: session
  } do
    answer(&Plug.Conn.send_resp(&1, 204, ""))

    assert SessionStore.connect(session, "shared", %{"username" => "ehos_sessions"}) == :ok
    assert_received {:openbao, "POST", "/v1/database/config/shared", _body}

    assert SessionStore.put_role(session, "ehos_x_read", %{"db_name" => "shared"}) == :ok
    assert_received {:openbao, "POST", "/v1/database/roles/ehos_x_read", _body}

    assert SessionStore.delete_role(session, "ehos_x_read") == :ok
    assert_received {:openbao, "DELETE", "/v1/database/roles/ehos_x_read", ""}

    assert SessionStore.revoke(session, "ehos_x_read") == :ok

    assert_received {:openbao, "POST", "/v1/sys/leases/revoke-prefix/database/creds/ehos_x_read/",
                     body}

    assert Jason.decode!(body) == %{"sync" => true}
  end

  test "removing a role that is not there succeeds", %{session: session} do
    answer(json(404, %{"errors" => []}))
    assert SessionStore.delete_role(session, "ehos_x_read") == :ok
  end

  test "any other answer is unavailable, and the log says the step and the status, not the password",
       %{session: session} do
    answer(json(500, %{"errors" => ["the-password echoed"]}))

    log =
      capture_log(fn ->
        assert SessionStore.keep_password(session, "shared", "the-password") ==
                 {:error, :unavailable}

        assert SessionStore.connect(session, "shared", %{"password" => "the-password"}) ==
                 {:error, :unavailable}

        assert SessionStore.revoke(session, "ehos_x_read") == {:error, :unavailable}
      end)

    assert log =~ "OpenBao: keeping a password failed: answered 500"
    assert log =~ "OpenBao: writing a connection failed: answered 500"
    assert log =~ "OpenBao: revoking a role's credentials failed: answered 500"
    refute log =~ "the-password"
  end
end
