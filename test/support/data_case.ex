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
    # And the log-in page's requests (EhosWeb.LinkRequests), which do too.
    on_exit(fn -> link_requests_done() end)
    Ehos.ApplicationGroups.watch(tags)
    on_exit(&mocks_private/0)
    deployments_cluster_stub()
    rate_limit_stub()
    shown_status_stub()
    clock_stub()
    Ehos.SettingsStubs.real()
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
  @doc """
  Waits, at most a second, until no request of the log-in page runs (`EhosWeb.LinkRequests`): the
  page asks for a link after it answers, so a test waits for what it asked before it reads it.
  """
  @spec link_requests_done(non_neg_integer()) :: :ok
  def link_requests_done(attempts \\ 50)
  def link_requests_done(0), do: :ok

  def link_requests_done(attempts) do
    if Task.Supervisor.children(EhosWeb.LinkRequests) != [] do
      Process.sleep(20)
      link_requests_done(attempts - 1)
    else
      :ok
    end
  end

  defp promotion_mail_sent(0), do: :ok

  defp promotion_mail_sent(attempts) do
    if Task.Supervisor.children(Ehos.Promotions.WaitingMail) != [] do
      Process.sleep(20)
      promotion_mail_sent(attempts - 1)
    end
  end

  # D-160: the real time, unless a test says what time it is; it stubs the clock again then.
  defp clock_stub, do: Hammox.stub_with(Ehos.ClockMock, Ehos.ClockImpl)

  # D-160: calls are counted by the real counter, in ETS; a test of a refusal expects the limiter
  # to refuse, and the expectation is answered before this.
  defp rate_limit_stub do
    Hammox.stub(Ehos.RateLimitMock, :hit, &Ehos.RateLimitImpl.hit/4)
    Hammox.stub(Ehos.RateLimitMock, :get, &Ehos.RateLimitImpl.get/2)
    Hammox.stub(Ehos.RateLimitMock, :give_back, &Ehos.RateLimitImpl.give_back/1)
  end

  # D-160: a page's test reads the cluster each time it asks, so each test says what it answers.
  defp shown_status_stub do
    Hammox.stub(Ehos.Environments.ShownStatusMock, :read, fn _name, read -> read.() end)
    Hammox.stub(Ehos.Environments.ShownStatusMock, :forget, fn _name -> :ok end)
  end

  # D-100: creating an environment asks whether a deployment object still names its name, and a
  # teardown deletes deployments' objects. D-226: a write of a subscriber's deployment reads the
  # grants' times its object carries. A test that cares expects them itself; this answers the rest
  # as an empty cluster would.
  defp deployments_cluster_stub do
    Hammox.stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)
    Hammox.stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)

    Hammox.stub(Ehos.Deployments.ClusterMock, :deployment_spec, fn _name ->
      {:error, :not_found}
    end)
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
