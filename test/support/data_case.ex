defmodule Ehos.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use Ehos.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate
  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      alias Ehos.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Ehos.DataCase
    end
  end

  setup tags do
    Ehos.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Ehos.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
    # Run before the owner stops: a promotion's mail reads the database off the test's process.
    on_exit(fn -> promotion_mail_sent(50) end)
    Ehos.ApplicationGroups.watch(tags)
    on_exit(&mocks_private/0)
    deployments_cluster_stub()
    rate_limit_stub()
    clock_stub()
    mail_stub()
    environments_stub()
    sign_in_stub()
    four_eyes_stub()
    installation_stub()
    version_stub()
  end

  # #1104: a module that sets the mocks global, or Req.Test shared, holds that mode for its test's
  # process until the process's exit reaches their ownership server. ExUnit starts the next test
  # once this one's on_exit callbacks have run, not once its process has exited, so the next test's
  # stubs, these below included, could be refused. Each test gives the modes back as it ends.
  defp mocks_private do
    Hammox.set_mox_private()
    Req.Test.set_req_test_to_private()
  end

  # D-151: a request's mail works out whom to tell in a task of its own, through this test's
  # sandbox. Waited for, briefly, so it does not outlive the sandbox and crash; tasks of tests that
  # run beside this one are waited for too, within the same second.
  defp promotion_mail_sent(0), do: :ok

  defp promotion_mail_sent(attempts) do
    if Task.Supervisor.children(Ehos.Promotions.WaitingMail) != [] do
      Process.sleep(20)
      promotion_mail_sent(attempts - 1)
    end
  end

  # D-160: the installation's mail settings and a relay that takes each message, unless a test
  # expects mail off or refused.
  defp mail_stub do
    Hammox.stub_with(Ehos.Mailer.SettingsMock, Ehos.Mailer.SettingsImpl)
    Hammox.stub_with(Ehos.Mailer.DeliveryMock, Ehos.Mailer.DeliveryImpl)
  end

  # D-160: the installation's caps and quotas, unless a test stubs others.
  defp environments_stub,
    do: Hammox.stub_with(Ehos.Environments.SettingsMock, Ehos.Environments.SettingsImpl)

  # D-160: the installation's sign-in limits, unless a test stubs others.
  defp sign_in_stub, do: Hammox.stub_with(Ehos.SignIn.SettingsMock, Ehos.SignIn.SettingsImpl)

  # D-128: four eyes on, which the tests of promotion prove; a test of an installation of one person
  # stubs it off.
  defp four_eyes_stub, do: Hammox.stub(Ehos.Promotions.SettingsMock, :four_eyes?, fn -> true end)

  # D-160: what the installation's chart says, unless a test stubs another description.
  defp installation_stub,
    do: Hammox.stub_with(Ehos.Installation.SettingsMock, Ehos.Installation.SettingsImpl)

  # D-160: the build's commit, unless a test stubs another.
  defp version_stub, do: Hammox.stub_with(Ehos.Version.SettingsMock, Ehos.Version.SettingsImpl)

  # D-160: the real time, unless a test says what time it is; it stubs the clock again then.
  defp clock_stub, do: Hammox.stub(Ehos.ClockMock, :utc_now, &Ehos.ClockImpl.utc_now/0)

  # D-160: calls are counted by the real counter, in ETS; a test of a refusal expects the limiter
  # to refuse, and the expectation is answered before this.
  defp rate_limit_stub do
    Hammox.stub(Ehos.RateLimitMock, :hit, &Ehos.RateLimitImpl.hit/4)
    Hammox.stub(Ehos.RateLimitMock, :get, &Ehos.RateLimitImpl.get/2)
  end

  # D-100: creating an environment asks whether a deployment object still names its name, and a
  # teardown deletes deployments' objects. A test that cares expects them itself; this answers the
  # rest as an empty cluster would.
  defp deployments_cluster_stub do
    Hammox.stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)
    Hammox.stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
