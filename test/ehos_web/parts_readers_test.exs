defmodule EhosWeb.PartsReadersTest do
  # The places are the node's: a test that holds them all runs alone.
  use EhosWeb.ConnCase, async: false

  alias EhosWeb.PartsReaders

  # Holds a place until told to let go, or until it or the test ends.
  defp hold do
    test = self()

    holder =
      spawn_link(fn ->
        PartsReaders.run(fn ->
          send(test, {:holding, self()})
          receive do: (:let_go -> :ok)
        end)
      end)

    assert_receive {:holding, ^holder}
    holder
  end

  defp hold_all, do: for(_n <- 1..PartsReaders.max(), do: hold())

  test "runs as many at once as there are places, and answers busy past them" do
    holders = hold_all()

    assert PartsReaders.run(fn -> :ran end) == {:error, :busy}

    send(hd(holders), :let_go)
    assert PartsReaders.run(fn -> :ran end) == :ran

    Enum.each(holders, &send(&1, :let_go))
  end

  test "gives a place back when its holder ends without returning" do
    [holder | holders] = hold_all()

    Process.unlink(holder)
    Process.exit(holder, :kill)
    assert PartsReaders.run(fn -> :ran end) == :ran

    Enum.each(holders, &send(&1, :let_go))
  end

  test "gives a place back when its function raises" do
    assert_raise RuntimeError, fn -> PartsReaders.run(fn -> raise "refused" end) end
    holders = hold_all()
    assert PartsReaders.run(fn -> :ran end) == {:error, :busy}
    Enum.each(holders, &send(&1, :let_go))
  end

  for {controller, path} <- [
        {EhosWeb.BuildController, "/api/v1/applications/ledger/builds"},
        {EhosWeb.DeploymentController, "/api/v1/deployments"}
      ] do
    test "#{inspect(controller)} answers a create 429 while every place is held" do
      holders = hold_all()

      conn = unquote(controller).call(build_conn(:post, unquote(path)), :create)

      assert %{"error" => "too_many_calls"} = json_response(conn, 429)
      assert get_resp_header(conn, "retry-after") == ["1"]

      Enum.each(holders, &send(&1, :let_go))
    end
  end
end
