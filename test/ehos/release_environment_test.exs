defmodule Ehos.ReleaseEnvironmentTest do
  use Ehos.DataCase, async: true

  import ExUnit.CaptureIO

  alias Ehos.Environments
  alias Ehos.Release
  alias Mix.Tasks.Ehos.Environment.Create

  test "the release command creates an environment and says so" do
    output =
      capture_io(fn -> assert Release.create_environment("production", "production") == :ok end)

    assert output =~ "Created the production environment production."
    assert Environments.get_environment_by_name("production").type == :production
  end

  test "an environment that is refused raises with the reasons" do
    assert_raise ArgumentError, ~r/cannot create environment "Prod".*name/, fn ->
      Release.print_environment("Prod", "production")
    end

    assert_raise ArgumentError, ~r/cannot create environment "uat".*type/, fn ->
      Release.print_environment("uat", "staging")
    end
  end

  test "mix ehos.environment.create creates from source, and says how to call it" do
    output = capture_io(fn -> Create.run(["review-1", "--type", "ephemeral"]) end)

    assert output =~ "Created the ephemeral environment review-1."
    assert Environments.get_environment_by_name("review-1")

    for args <- [
          [],
          ["review-2"],
          ["review-2", "--type"],
          ["a", "b", "--type", "ephemeral"],
          ["x", "--kind", "ephemeral"]
        ] do
      assert_raise Mix.Error,
                   "usage: mix ehos.environment.create NAME --type production|ephemeral",
                   fn ->
                     Create.run(args)
                   end
    end
  end
end
