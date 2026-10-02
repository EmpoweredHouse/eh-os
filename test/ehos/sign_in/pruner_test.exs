defmodule Ehos.SignIn.PrunerTest do
  # #129: the pruner forgets ended sessions on its own, every interval, and a pass the database
  # does not answer is logged and made again on the next. The governance plane starts it when it
  # is enabled.
  #
  # Not async: the pruner is its own process, which the sandbox is shared with, and one test sets
  # the application's environment.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog

  alias Ehos.SignIn
  alias Ehos.SignIn.{EndedSession, Pruner}

  @moduletag evidence: "D-64"

  test "prunes every interval, and goes on when a pass fails" do
    test = self()
    {:ok, passes} = Agent.start_link(fn -> 0 end)

    old =
      Repo.insert!(%EndedSession{
        sid: "sid-#{System.unique_integer([:positive])}",
        ended_at: System.os_time(:second) - SignIn.absolute_limit_seconds() - 60
      })

    prune = fn ->
      pass = Agent.get_and_update(passes, &{&1 + 1, &1 + 1})

      if pass == 1,
        do: raise(DBConnection.ConnectionError, "the database did not answer"),
        else: :ok = SignIn.prune_ended_sessions()

      send(test, {:pruned, pass})
      :ok
    end

    log =
      capture_log(fn ->
        start_supervised!({Pruner, name: :pruner_under_test, interval: 10, prune: prune})
        assert_receive {:pruned, 2}
        assert_receive {:pruned, 3}
        stop_supervised!(Pruner)
      end)

    assert log =~ "ended sign-in sessions could not be pruned: the database did not answer"
    refute Repo.get(EndedSession, old.sid)
  end

  test "is started on a governance node when enabled, and not otherwise" do
    previous = Application.get_env(:ehos, Pruner)
    on_exit(fn -> Application.put_env(:ehos, Pruner, previous) end)

    Application.put_env(:ehos, Pruner, enabled: true)
    assert Pruner in Ehos.Application.children(:governance)

    Application.put_env(:ehos, Pruner, enabled: false)
    refute Pruner in Ehos.Application.children(:governance)
    refute Pruner in Ehos.Application.children(:operator)
  end
end
