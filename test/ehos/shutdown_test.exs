defmodule Ehos.ShutdownTest do
  use ExUnit.Case, async: true

  # The chart's terminationGracePeriodSeconds (30) covers its preStop pause (5) and this drain.
  test "on shutdown the endpoint drains open requests for 15 seconds, before the database stops" do
    http = Application.fetch_env!(:ehos, EhosWeb.Endpoint)[:http]
    assert get_in(http, [:thousand_island_options, :shutdown_timeout]) == 15_000

    # A supervisor stops its children in reverse order: the database outlives the endpoint.
    children =
      %{Ehos.Application.settings() | role: :governance}
      |> Ehos.Application.children()
      |> Enum.map(&Supervisor.child_spec(&1, []).id)
      |> Enum.filter(&(&1 in [Ehos.Repo, EhosWeb.Endpoint]))

    assert children == [Ehos.Repo, EhosWeb.Endpoint]
  end
end
