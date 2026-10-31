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

  A module whose mocks other processes use without an allowance tags itself
  `@moduletag :mox_global`, instead of `setup :set_mox_global`, so that Mox is in global mode
  for its test before anything is stubbed.
  """
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Ehos.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
    # Run before the owner stops: a promotion's mail reads the database off the test's process.
    on_exit(fn -> promotion_mail_sent(50) end)
    Ehos.ApplicationGroups.watch(tags)
    mox_mode(tags)
    deployments_cluster_stub()
  end

  # #1104: ExUnit starts a test once the one before it has finished, not once its process has
  # exited, so Mox can still be global for that process, which only its exit undoes. Setting the
  # mode, either one, makes it this test's before the stubs below.
  defp mox_mode(%{mox_global: true} = tags), do: Mox.set_mox_global(tags)
  defp mox_mode(_tags), do: Mox.set_mox_private()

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

  # D-100: creating an environment asks whether a deployment object still names its name, and a
  # teardown deletes deployments' objects. A test that cares expects them itself; this answers the
  # rest as an empty cluster would.
  defp deployments_cluster_stub do
    Mox.stub(Ehos.Deployments.ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)
    Mox.stub(Ehos.Deployments.ClusterMock, :delete_deployment, fn _name -> :ok end)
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
