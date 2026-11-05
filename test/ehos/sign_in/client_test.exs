defmodule Ehos.SignIn.ClientTest do
  use ExUnit.Case, async: true

  alias Ehos.SignIn.Client

  @moduletag evidence: "D-89"

  doctest Ehos.SignIn.Client

  test "the terminal's sign-in lives seven days, three unused; a page's twelve hours, one unused" do
    assert Client.limits(Client.terminal()) == %{absolute: 7 * 86_400, idle: 3 * 86_400}

    assert Client.from_env!(%{}) == [workload_limits: %{absolute: 12 * 3600, idle: 3600}]
  end

  describe "a workload's limits as the chart gives them (D-113)" do
    @describetag evidence: "D-113"

    test "are read from the environment, both or neither, and refused otherwise" do
      assert Client.from_env!(%{"OTHER" => "x"}) ==
               [workload_limits: %{absolute: 43_200, idle: 3_600}]

      assert Client.from_env!(%{
               "EHOS_SIGN_IN_ABSOLUTE" => "43200",
               "EHOS_SIGN_IN_IDLE" => "3600"
             }) == [workload_limits: %{absolute: 43_200, idle: 3_600}]

      for env <- [%{"EHOS_SIGN_IN_ABSOLUTE" => "43200"}, %{"EHOS_SIGN_IN_IDLE" => "3600"}] do
        assert_raise ArgumentError, ~r/set together or not at all/, fn ->
          Client.from_env!(env)
        end
      end

      assert_raise ArgumentError,
                   "EHOS_SIGN_IN_ABSOLUTE, EHOS_SIGN_IN_IDLE: the idle limit is longer than the absolute one",
                   fn ->
                     Client.from_env!(%{
                       "EHOS_SIGN_IN_ABSOLUTE" => "3600",
                       "EHOS_SIGN_IN_IDLE" => "7200"
                     })
                   end
    end

    test "are read as whole seconds, idle at most absolute" do
      assert Client.workload_limits("43200", "3600") == {:ok, %{absolute: 43_200, idle: 3_600}}
      assert Client.workload_limits("3600", "3600") == {:ok, %{absolute: 3_600, idle: 3_600}}
    end

    test "are refused, saying why, when not whole seconds within a minute and 366 days" do
      # The message never holds the value refused, which the environment gave.
      for {absolute, idle, message} <- [
            {"12h", "3600", "the absolute limit must be whole seconds from 60 to 31622400"},
            {"43200", "", "the idle limit must be whole seconds from 60 to 31622400"},
            {"59", "59", "the absolute limit must be whole seconds"},
            {"31622401", "3600", "the absolute limit must be whole seconds"},
            {"-1", "3600", "the absolute limit must be whole seconds"},
            {"3600", "3601", "the idle limit is longer than the absolute one"}
          ] do
        assert {:error, reason} = Client.workload_limits(absolute, idle)
        assert reason =~ message
        refute reason =~ inspect(absolute)
        refute reason =~ inspect(idle)
      end
    end
  end

  test "the terminal is public: no key, no address, no application, no resource" do
    terminal = Client.terminal()

    assert Client.terminal?(terminal)
    assert terminal.client_id == Client.terminal_id()
    assert terminal.jwks == %{"keys" => []}
    assert is_nil(terminal.redirect_uri) and is_nil(terminal.own)
    assert terminal.resources == %{}
    refute Client.calls_as_itself?(terminal)
  end

  test "a loopback redirect has a port, the path /callback, and nothing after it" do
    for uri <- [
          "http://127.0.0.1:0/callback",
          "http://127.0.0.1:080/callback",
          "http://127.0.0.1:53682/callback/",
          "http://127.0.0.1:53682/callback#x",
          "http://127.0.0.2:53682/callback",
          "http://user@127.0.0.1:53682/callback",
          nil
        ] do
      refute Client.loopback?(uri), inspect(uri)
    end
  end
end
