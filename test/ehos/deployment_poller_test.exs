defmodule Ehos.DeploymentPollerTest do
  # D-65: the poller passes on its own, every interval, and a list the cluster does not answer is
  # logged and tried again on the next pass. The governance plane starts it when it is enabled.
  #
  # Not async: the poller is its own process, which the mock and the sandbox are shared with, and
  # one test sets the application's environment.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Deployments.{ClusterMock, Poller}

  @moduletag evidence: "D-65"

  setup :set_mox_global
  setup :verify_on_exit!

  test "lists the deployments' objects every interval, and goes on when the list fails" do
    test = self()
    {:ok, attempts} = Agent.start_link(fn -> 0 end)

    stub(ClusterMock, :deployment_objects, fn ->
      attempt = Agent.get_and_update(attempts, &{&1 + 1, &1 + 1})
      send(test, {:listed, attempt})
      if attempt == 1, do: {:error, :timeout}, else: {:ok, %{}}
    end)

    log =
      capture_log(fn ->
        start_supervised!({Poller, name: :poller_under_test, interval: 10})
        # A pass whose list answers then reads the database, which a loaded test run can slow
        # past the default 100 ms; the interval is what is tested, not how fast a pass is.
        assert_receive {:listed, 1}, 1_000
        assert_receive {:listed, 2}, 1_000
        assert_receive {:listed, 3}, 1_000
        stop_supervised!(Poller)
      end)

    assert log =~
             "the deployments' objects could not be listed: the Kubernetes API did not answer in time"
  end

  test "a pass deletes the secrets' values OpenBao has not deleted yet (#503, #506)" do
    test = self()
    stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

    Req.Test.stub(Ehos.Cluster.SecretStore, fn conn ->
      case conn.method do
        "POST" ->
          Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

        "DELETE" ->
          send(test, {:deleted, conn.request_path})
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)

    :ok = Ehos.Secrets.queued(["environments/a/app/key"])

    assert {:ok, []} = Poller.pass()
    assert_received {:deleted, "/v1/ehos/metadata/environments/a/app/key"}
    assert Ehos.Repo.all(Ehos.Secrets.Deletion) == []
  end

  test "is started on a governance node when enabled, and not otherwise" do
    previous = Application.get_env(:ehos, Poller)
    on_exit(fn -> Application.put_env(:ehos, Poller, previous) end)

    Application.put_env(:ehos, Poller, enabled: true)
    assert Poller in Ehos.Application.children(:governance)

    Application.put_env(:ehos, Poller, enabled: false)
    refute Poller in Ehos.Application.children(:governance)
    refute Poller in Ehos.Application.children(:operator)
  end
end
