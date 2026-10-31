defmodule Ehos.Operator.EnvironmentControllerUnconfiguredTest do
  # An operator run without the chart's settings realises nothing, and says why.
  #
  # Not async: it removes the settings every other test reads from the application's environment.
  use ExUnit.Case, async: false
  use Bonny.Axn.Test

  import Mox

  alias Ehos.Operator.EnvironmentController

  @moduletag evidence: "D-55"
  @moduletag :capture_log

  # #1104: Mox may still be global for the test before this one, so the mode is made this
  # test's before it stubs, as Ehos.DataCase does.
  setup :set_mox_private
  setup :verify_on_exit!

  setup do
    config = Application.get_env(:ehos, Ehos.Operator)
    Application.put_env(:ehos, Ehos.Operator, Keyword.delete(config, :environment))
    on_exit(fn -> Application.put_env(:ehos, Ehos.Operator, config) end)
  end

  test "an environment is reported NotConfigured, and nothing is made" do
    resource = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{
        "name" => "production",
        "namespace" => "ehos-system",
        "generation" => 1,
        "finalizers" => [EnvironmentController.finalizer()]
      },
      "spec" => %{"type" => "production"}
    }

    result =
      :add
      |> axn(resource: resource, conn: %K8s.Conn{})
      |> EnvironmentController.call(EnvironmentController.init([]))

    assert [
             %{"type" => "Ready", "status" => "False", "reason" => "NotConfigured"},
             %{"type" => "QuotaClamped", "status" => "Unknown"}
           ] = status(result)["conditions"]
  end
end
