defmodule Ehos.ChannelBindingTest do
  use ExUnit.Case, async: true

  alias Ehos.ChannelBinding

  doctest ChannelBinding

  @moduletag evidence: "D-240"

  describe "from_env!/2" do
    test "gives Postgrex's value for each value the installer can set" do
      assert ChannelBinding.from_env!(%{"PGCHANNELBINDING" => "require"}, "PGCHANNELBINDING") ==
               :require

      assert ChannelBinding.from_env!(%{"PGCHANNELBINDING" => "prefer"}, "PGCHANNELBINDING") ==
               :prefer

      assert ChannelBinding.from_env!(%{"PGCHANNELBINDING" => "disable"}, "PGCHANNELBINDING") ==
               :disable
    end

    test "requires channel binding when the variable is not set or is empty" do
      assert ChannelBinding.from_env!(%{}, "DATABASE_CHANNEL_BINDING") == :require

      assert ChannelBinding.from_env!(
               %{"DATABASE_CHANNEL_BINDING" => ""},
               "DATABASE_CHANNEL_BINDING"
             ) ==
               :require
    end

    test "reads only the variable it is given" do
      env = %{"PGCHANNELBINDING" => "disable"}

      assert ChannelBinding.from_env!(env, "DATABASE_CHANNEL_BINDING") == :require
    end

    test "refuses any other value, and names the variable but not the value" do
      for value <- ["REQUIRE", "allow", "true", " require"] do
        error =
          assert_raise ArgumentError, fn ->
            ChannelBinding.from_env!(
              %{"DATABASE_CHANNEL_BINDING" => value},
              "DATABASE_CHANNEL_BINDING"
            )
          end

        assert error.message ==
                 "DATABASE_CHANNEL_BINDING is not require, prefer or disable. " <>
                   "Set it to one of these values, or unset it to require channel binding."
      end
    end
  end

  describe "parse/1" do
    test "gives Postgrex's value for each value, and require for none" do
      assert Enum.map([nil, "", "require", "prefer", "disable"], &ChannelBinding.parse/1) == [
               {:ok, :require},
               {:ok, :require},
               {:ok, :require},
               {:ok, :prefer},
               {:ok, :disable}
             ]
    end

    test "refuses any other value, of any kind" do
      assert Enum.map(["REQUIRE", "allow", :require, true], &ChannelBinding.parse/1) ==
               [:error, :error, :error, :error]
    end
  end
end
