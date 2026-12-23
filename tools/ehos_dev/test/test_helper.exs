# The credo checks' tests (test/credo/) run in Credo's own services. `mix check` runs `mix credo`
# in this VM before the tests, which starts those services without the application; starting the
# application then finds them running, which is as good (#1363).
case Application.ensure_all_started(:credo) do
  {:ok, _apps} -> :ok
  {:error, {:credo, {{:already_started, _services}, _start}}} -> :ok
end

# D-245: a server with systemd in a container, which needs Docker and downloads packages; CI runs it on
# its own (test/ehos/dev/server_logs_test.exs).
ExUnit.start(exclude: [:server_logs])
