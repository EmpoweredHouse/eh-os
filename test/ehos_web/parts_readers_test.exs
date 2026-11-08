defmodule EhosWeb.PartsReadersTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias EhosWeb.PartsReaders

  defp conn_of(scope, jti \\ nil),
    do: build_conn() |> assign(:current_scope, scope) |> assign(:credential_jti, jti)

  # Reads as `conn`'s caller until told to let go, or until it or the test ends.
  defp hold(conn) do
    test = self()

    holder =
      spawn_link(fn ->
        PartsReaders.read(conn, fn ->
          send(test, {:holding, self()})
          receive do: (:let_go -> conn)
        end)

        send(test, {:let_go, self()})
      end)

    assert_receive {:holding, ^holder}
    holder
  end

  defp wait_until(done?, tries \\ 100) do
    cond do
      done?.() -> :ok
      tries == 0 -> flunk("not within a second")
      true -> Process.sleep(10) && wait_until(done?, tries - 1)
    end
  end

  defp read(conn), do: PartsReaders.read(conn, fn -> Plug.Conn.send_resp(conn, 200, "read") end)

  defp identity_scope do
    identity = %Ehos.DeploymentIdentities.DeploymentIdentity{id: Ecto.UUID.generate()}
    %Scope{deployment_identity: identity}
  end

  test "a person reads one at a time, and another person meanwhile" do
    grace = Scope.for_person(person_fixture())
    holder = hold(conn_of(grace))

    conn = read(conn_of(grace))

    assert json_response(conn, 429) == %{
             "error" => "too_many_calls",
             "message" => "Too many calls. Try again in 1 seconds."
           }

    assert get_resp_header(conn, "retry-after") == ["1"]

    assert read(conn_of(Scope.for_person(person_fixture()))).status == 200

    send(holder, :let_go)
    assert_receive {:let_go, ^holder}
    assert read(conn_of(grace)).status == 200
  end

  test "a pipeline's credential reads one at a time, and its identity four" do
    scope = identity_scope()
    _holders = for n <- 1..4, do: hold(conn_of(scope, "jti-#{n}"))

    assert json_response(read(conn_of(scope, "jti-1")), 429)
    assert json_response(read(conn_of(scope, "jti-5")), 429)
    assert read(conn_of(identity_scope(), "jti-of-another")).status == 200
  end

  test "gives a place back when its holder ends without answering" do
    grace = Scope.for_person(person_fixture())
    holder = hold(conn_of(grace))

    Process.unlink(holder)
    ref = Process.monitor(holder)
    Process.exit(holder, :kill)
    assert_receive {:DOWN, ^ref, :process, ^holder, :killed}
    # The Registry learns of the exit on its own, a moment later.
    wait_until(fn -> Registry.count_match(PartsReaders, "person:#{grace.person.id}", :_) == 0 end)

    assert read(conn_of(grace)).status == 200
  end

  test "gives a place back when its function raises" do
    grace = Scope.for_person(person_fixture())
    assert_raise RuntimeError, fn -> PartsReaders.read(conn_of(grace), fn -> raise "no" end) end
    assert read(conn_of(grace)).status == 200
  end

  for {controller, path} <- [
        {EhosWeb.BuildController, "/api/v1/applications/ledger/builds"},
        {EhosWeb.DeploymentController, "/api/v1/deployments"}
      ] do
    test "#{inspect(controller)} answers a create 429 while its caller reads another" do
      grace = Scope.for_person(person_fixture())
      _holder = hold(conn_of(grace))

      conn =
        build_conn(:post, unquote(path))
        |> assign(:current_scope, grace)
        |> unquote(controller).call(:create)

      assert json_response(conn, 429) == %{
               "error" => "too_many_calls",
               "message" => "Too many calls. Try again in 1 seconds."
             }
    end
  end
end
