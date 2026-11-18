defmodule Ehos.DeploymentsWaitingTest do
  # D-170: why a deployment waits for its data on a database outside the installation, as the
  # operator says it, which the console shows; the cluster is read only for such a deployment.
  use Ehos.DataCase, async: true

  import Hammox

  alias Ehos.Applications.Application
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments.Environment
  alias Ehos.Resources.{Binding, Resource}

  @moduletag evidence: "D-170"

  setup :verify_on_exit!

  setup do
    application = Repo.insert!(%Application{name: "w#{System.unique_integer([:positive])}"})

    %{
      application: application,
      deployment: %Deployment{state: :activating, application_id: application.id},
      environment: %Environment{name: "staging"},
      outside: %Binding{resource: %Resource{provider: "external"}},
      name: "#{application.name}-staging"
    }
  end

  test "says the operator's reason while the deployment waits for its data outside", c do
    name = c.name

    expect(ClusterMock, :deployment_data_ready, fn ^name ->
      {:ok, %{"status" => "False", "reason" => "ResourceNotFit", "message" => "It fails."}}
    end)

    assert Deployments.waiting(c.deployment, c.application, c.environment, c.outside) ==
             %{reason: "ResourceNotFit", message: "It fails."}
  end

  test "is nil once the data is ready, without a condition, or when the object cannot be read",
       c do
    for answer <- [
          {:ok, %{"status" => "True", "reason" => "Granted", "message" => "Ready."}},
          {:ok, nil},
          {:ok, %{"status" => "False", "reason" => 1, "message" => nil}},
          {:error, :timeout}
        ] do
      expect(ClusterMock, :deployment_data_ready, fn _name -> answer end)
      assert Deployments.waiting(c.deployment, c.application, c.environment, c.outside) == nil
    end
  end

  test "reads nothing for a deployment not activating, on an instance, or with no data", c do
    expect(ClusterMock, :deployment_data_ready, 0, fn _name -> {:ok, nil} end)
    instance = %Binding{resource: %Resource{provider: "cloudnativepg"}}

    assert Deployments.waiting(
             %{c.deployment | state: :active},
             c.application,
             c.environment,
             c.outside
           ) == nil

    assert Deployments.waiting(c.deployment, c.application, c.environment, instance) == nil
    assert Deployments.waiting(c.deployment, c.application, c.environment, nil) == nil
  end
end
