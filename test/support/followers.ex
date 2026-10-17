defmodule Ehos.Followers do
  @moduledoc """
  Lets a test end only once the log followers it started have gone (D-97, #614). A follower asks
  the database every check while it lives; one still asking when its test ends loses the sandbox's
  connection under it, and can fail a test that runs after it.
  """

  import ExUnit.Assertions

  alias Ehos.Telemetry

  @doc """
  Lets go of every follower `principal_id` has, and waits for each to go. A follower stops
  between its callbacks, so none is stopped in the middle of a write.
  """
  @spec let_go(term()) :: :ok
  def let_go(principal_id) do
    for {follower, _value} <- Registry.lookup(Ehos.Telemetry.Followers, principal_id) do
      ref = Process.monitor(follower)
      :ok = Telemetry.unfollow(follower)
      _down = assert_receive {:DOWN, ^ref, :process, ^follower, _reason}, 2_000
    end

    :ok
  end
end
