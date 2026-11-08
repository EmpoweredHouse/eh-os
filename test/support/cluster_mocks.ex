defmodule Ehos.ClusterMocks do
  @moduledoc """
  The cluster's answers most tests of deployments and environments need and none of them checks:
  each is a stub, so a test that calls none of them fails nothing. A test that expects a call
  says so in its own `mock_<callback>_once` or `mock_<callback>_n` helper.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Hammox

  @doc "Every application's objects are written."
  @spec mock_apply_application_ok() :: :ok
  def mock_apply_application_ok do
    stub(Ehos.Deployments.ClusterMock, :apply_application, fn _name -> :ok end)
    :ok
  end

  @doc "Every deployment's object is written."
  @spec mock_apply_deployment_ok() :: :ok
  def mock_apply_deployment_ok do
    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn _spec -> :ok end)
    :ok
  end

  @doc "No environment has an object yet."
  @spec mock_environment_status_not_found() :: :ok
  def mock_environment_status_not_found do
    stub(Ehos.Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    :ok
  end

  @doc "Every environment's object is written."
  @spec mock_apply_environment_ok() :: :ok
  def mock_apply_environment_ok do
    stub(Ehos.Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)
    :ok
  end
end
