defmodule Ehos.DeploymentIdentities.GitHubAppTest do
  # D-222: the installation's GitHub App, read from the environment the chart gives the governance
  # plane. With no client id there is no app; a client id with no secret stops the node at boot.
  use ExUnit.Case, async: true

  alias Ehos.DeploymentIdentities.{GitHubApp, GitHubAppImpl, GitHubAppMock}

  @moduletag evidence: "D-222"

  @secret "fixture-client-secret-0123456789"

  test "a client id and its secret are the installation's app" do
    env = %{"GITHUB_APP_CLIENT_ID" => "Iv23liFixture01", "GITHUB_APP_CLIENT_SECRET" => @secret}

    assert GitHubApp.from_env!(env) == [
             app: %GitHubApp{client_id: "Iv23liFixture01", client_secret: @secret}
           ]
  end

  test "no client id, or an empty one, means no app" do
    assert GitHubApp.from_env!(%{}) == [app: :none]
    assert GitHubApp.from_env!(%{"GITHUB_APP_CLIENT_ID" => ""}) == [app: :none]
  end

  test "a client id with no secret stops the node, naming the variable and not its value" do
    for env <- [
          %{"GITHUB_APP_CLIENT_ID" => "Iv23liFixture01"},
          %{"GITHUB_APP_CLIENT_ID" => "Iv23liFixture01", "GITHUB_APP_CLIENT_SECRET" => ""}
        ] do
      error = assert_raise ArgumentError, fn -> GitHubApp.from_env!(env) end

      assert Exception.message(error) ==
               "GITHUB_APP_CLIENT_SECRET must be set when GITHUB_APP_CLIENT_ID is"
    end
  end

  test "a client id that is not one stops the node, without the value" do
    env = %{"GITHUB_APP_CLIENT_ID" => "not an id\n", "GITHUB_APP_CLIENT_SECRET" => @secret}
    error = assert_raise ArgumentError, fn -> GitHubApp.from_env!(env) end

    assert Exception.message(error) ==
             "GITHUB_APP_CLIENT_ID must be a GitHub App's client id: letters, digits and dots"
  end

  test "the client secret does not show when the app is inspected" do
    shown = inspect(%GitHubApp{client_id: "Iv23liFixture01", client_secret: @secret})

    refute shown =~ @secret
    assert shown =~ "Iv23liFixture01"
  end

  test "the tests run with no app, read from the configuration, and expect it of the mock" do
    assert GitHubAppImpl.app() == :none
    assert GitHubApp.current() == GitHubAppMock
  end
end
