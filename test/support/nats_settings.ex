defmodule Ehos.NatsSettings do
  @moduledoc """
  The NATS settings the operator reads from the chart's defaults (D-206), for tests: the server the
  chart names, its 10 GiB volume at 90 %, streams of at most 1 GiB kept for 7 days, and the accounts of each type
  of environment as `deploy/charts/ehos/values.yaml` sets them.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Operator.Nats.Settings

  @doc "The chart's defaults, with `changes` over them."
  @spec settings(map()) :: Settings.t()
  def settings(changes \\ %{}) do
    struct!(
      %Settings{
        host: "ehos-nats.ehos-system.svc.cluster.local",
        port: 4222,
        store_bytes: 9_663_676_416,
        stream_max_bytes: 1_073_741_824,
        stream_max_age: 604_800,
        accounts: %{
          "production" => %{streams: 4, consumers: 64},
          "ephemeral" => %{streams: 1, consumers: 16}
        }
      },
      changes
    )
  end
end
