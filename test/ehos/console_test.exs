defmodule Ehos.ConsoleTest do
  # D-90: what the installer said the installation is, read from EHOS_INSTALLATION and refused
  # when it is not a description, beside the console's address (D-33). Moved with the code from
  # Ehos.InstallationTest.
  use ExUnit.Case, async: true

  alias Ehos.Console

  @moduletag evidence: "D-90"

  setup {Ehos.SettingsStubs, :real}

  doctest Ehos.Console, only: [from_env!: 1]

  describe "description/0, from_env!/1 and settings/1" do
    test "an installation that says nothing has only the console's address" do
      assert Console.description() == %{
               name: nil,
               provider: nil,
               region: nil,
               size: nil,
               console: "https://ehos.test"
             }
    end

    test "reads what the chart gives" do
      assert Console.settings(
               ~s({"name":"trial","provider":"oci","region":"eu-frankfurt-1","size":"4 OCPUs, 24 GB"})
             ) ==
               {:ok,
                %{
                  name: "trial",
                  provider: "oci",
                  region: "eu-frankfurt-1",
                  size: "4 OCPUs, 24 GB"
                }}

      assert Console.settings("{}") == {:ok, %{}}

      # The chart's check, Go's [[:cntrl:]], is ASCII's; so is this one, or a value the chart
      # accepted would stop the governance plane at boot (#349's review).
      assert Console.settings(~s({"size":"a\\u0085b"})) == {:ok, %{size: "a\u0085b"}}
    end

    test "is configured from EHOS_INSTALLATION, nothing said when it is unset, and refused otherwise" do
      nothing = %{name: nil, provider: nil, region: nil, size: nil}

      assert Console.from_env!(%{}) ==
               [description: nothing]

      assert Console.from_env!(%{"EHOS_INSTALLATION" => ~s({"name":"trial"})}) ==
               [description: %{nothing | name: "trial"}]

      assert_raise ArgumentError,
                   "EHOS_INSTALLATION: the installation's description is not a JSON object",
                   fn -> Console.from_env!(%{"EHOS_INSTALLATION" => "[]"}) end
    end

    test "refuses what is not a description" do
      assert Console.settings("[]") ==
               {:error, "the installation's description is not a JSON object"}

      assert Console.settings(~s({"name":"a","owner":"b"})) ==
               {:error, "the installation's description has fields EHOS does not know: owner"}

      for value <- [
            ~s(""),
            "1",
            ~s("a\\nb"),
            ~s("a\\u007fb"),
            ~s("#{String.duplicate("a", 101)}")
          ] do
        assert {:error, "the installation's region is not a line of text" <> _} =
                 Console.settings(~s({"region":#{value}}))
      end
    end
  end
end
