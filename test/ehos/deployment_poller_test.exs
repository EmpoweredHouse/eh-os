defmodule Ehos.DeploymentPollerTest do
  # D-65: the poller passes on its own, every interval, and a list the cluster does not answer is
  # logged and tried again on the next pass. The governance plane starts it when it is enabled.
  #
  # Not async: the poller is its own process, which the mock and the sandbox are shared with, and
  # one test sets the application's environment.
  use Ehos.DataCase, async: false

  import Ehos.MigrationsFixtures
  import Ehos.OpenBao
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Deployments.{ClusterMock, Poller}

  @moduletag evidence: "D-65"

  setup :set_mox_global
  setup :verify_on_exit!

  test "lists the deployments' objects every interval, and goes on when the list fails" do
    mock_deployment_objects_failing_first()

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
    mock_deployment_objects_none()
    stub_openbao()

    :ok = Ehos.Secrets.queued(["environments/a/app/key"])

    assert Poller.pass() == {:ok, []}
    assert_received {:openbao, :delete, "environments/a/app/key"}
    assert Ehos.Repo.all(Ehos.Secrets.Deletion) == []
  end

  @tag evidence: "#1593"
  test "a pass does nothing while an upgrade rolls out past this release" do
    mock_deployment_objects_never()
    apply_unknown_migration()

    assert Poller.pass() == {:ok, []}
  end

  test "is started on a governance node when enabled, and not otherwise" do
    assert Poller in Ehos.Application.children(governance(poller: true))
    refute Poller in Ehos.Application.children(governance(poller: false))
    refute Poller in Ehos.Application.children(%{governance([]) | role: :operator})
  end

  defp governance(starts),
    do: %{
      role: :governance,
      server?: false,
      health_port: nil,
      this_server: Ehos.Alerts.server("ehos-governance-0"),
      tls: nil,
      starts: Ehos.Application.starts!(starts)
    }

  # Each listing says its attempt; the first does not answer, the others list nothing.
  defp mock_deployment_objects_failing_first do
    test = self()
    {:ok, attempts} = Agent.start_link(fn -> 0 end)

    stub(ClusterMock, :deployment_objects, fn ->
      attempt = Agent.get_and_update(attempts, &{&1 + 1, &1 + 1})
      send(test, {:listed, attempt})
      if attempt == 1, do: {:error, :timeout}, else: {:ok, %{}}
    end)
  end

  defp mock_deployment_objects_none,
    do: stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

  defp mock_deployment_objects_never,
    do: expect(ClusterMock, :deployment_objects, 0, fn -> {:ok, %{}} end)
end
