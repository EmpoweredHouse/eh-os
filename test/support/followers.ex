defmodule Ehos.Followers do
  @moduledoc """
  Lets a test end only once the log followers it started have gone (D-97, #614). A follower asks
  the database every check while it lives; one still asking when its test ends loses the sandbox's
  connection under it, and can fail a test that runs after it.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions

  alias Ehos.Telemetry

  @doc """
  Lets go of every follower `principal_id` has, and waits for each to go. A follower stops
  between its callbacks, so none is stopped in the middle of a write; one still asking its store
  stops once the store answers or `answer_within` has passed, then writes its record, so this waits
  that long, at least a second, and a second more for the record.
  """
  @spec let_go(Ecto.UUID.t()) :: :ok
  def let_go(principal_id) do
    # The test's stub as it stands, or the installation's: a test that stubs other timings does so
    # before it follows.
    %{answer_within: answer_within} = Telemetry.Settings.current().timings()
    wait = max(answer_within, 1_000) + 1_000

    for {follower, _value} <- Registry.lookup(Ehos.Telemetry.Followers, principal_id) do
      ref = Process.monitor(follower)
      :ok = Telemetry.unfollow(follower)
      _down = assert_receive {:DOWN, ^ref, :process, ^follower, _reason}, wait
    end

    :ok
  end
end
