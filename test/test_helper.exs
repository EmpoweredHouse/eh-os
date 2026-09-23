Mox.defmock(Ehos.Dev.CommandRunnerMock, for: Ehos.Dev.CommandRunner)
Mox.defmock(Ehos.HealthMock, for: Ehos.Health)

# :cluster tests need a running local cluster and run with `mix test --only cluster`.
# :known_defect tests assert correct behaviour the code does not have yet; they stay visible and
# run with `mix test --include known_defect`. Tests proving a property or failure mode from
# docs/TESTING.md carry `@tag evidence: "FM-16"` so the evidence record can list them.
ExUnit.configure(exclude: [:cluster, :known_defect])
ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Ehos.Repo, :manual)
