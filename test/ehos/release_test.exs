defmodule Ehos.ReleaseTest do
  use ExUnit.Case, async: true

  alias Ehos.Release

  @moduletag evidence: "D-26"

  # Each task loads the application through the same check: migrations, invitations, rollbacks.
  test "a release's tasks refuse to run outside the governance role" do
    assert Release.governance!(:governance) == :ok

    assert_raise RuntimeError, ~r/runs as operator; set EHOS_ROLE=governance/, fn ->
      refused(:governance!, [:operator])
    end
  end

  # D-224: each role holds only the code it runs, about 130MiB less in each pod than when the
  # release loads every module at start.
  @tag evidence: "D-224"
  test "the release starts in interactive mode unless the environment sets RELEASE_MODE" do
    assert release_mode([{"RELEASE_MODE", nil}]) == "interactive"
    assert release_mode([{"RELEASE_MODE", "embedded"}]) == "embedded"
  end

  # The release's start script sources env.sh, then defaults RELEASE_MODE to embedded.
  defp release_mode(env) do
    {mode, 0} =
      System.cmd("sh", ["-c", ~s(. rel/env.sh.eex; printf %s "${RELEASE_MODE:-embedded}")],
        env: env
      )

    mode
  end

  # #2445: the migrations run as the database's owner, and a crash dump could hold its credentials.
  @tag :tmp_dir
  test "bin/migrate turns the VM's crash dump off", %{tmp_dir: tmp_dir} do
    File.cp!("rel/overlays/bin/migrate", Path.join(tmp_dir, "migrate"))
    release = Path.join(tmp_dir, "ehos")
    File.write!(release, ~s(#!/bin/sh\nprintf '%s %s' "${ERL_CRASH_DUMP_BYTES-unset}" "$*"\n))
    File.chmod!(release, 0o755)

    assert System.cmd("sh", [Path.join(tmp_dir, "migrate")], env: [{"ERL_CRASH_DUMP_BYTES", nil}]) ==
             {"0 eval Ehos.Release.migrate", 0}
  end

  describe "waiting for the database" do
    test "is over as soon as the database answers" do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      check = fn ->
        case Agent.get_and_update(calls, &{&1 + 1, &1 + 1}) do
          3 -> :ok
          _earlier -> {:error, "connection refused"}
        end
      end

      assert Release.await(check, 5, 0) == :ok
      assert Agent.get(calls, & &1) == 3
    end

    test "gives up after the last attempt, with the last reason" do
      assert_raise RuntimeError, "gave up waiting: database: connection refused", fn ->
        Release.await(fn -> {:error, "database: connection refused"} end, 3, 0)
      end
    end
  end

  # Called through apply/3: Elixir's type checker sees that the call can only raise, which is what
  # the test holds.
  defp refused(task, args), do: apply(Release, task, args)
end
