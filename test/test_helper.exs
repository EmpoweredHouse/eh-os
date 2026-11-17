# :cluster tests need a running local cluster and run with
# `mix test --only cluster --timeout 600000`, which gives a module's restore in setup_all its time.
# :cluster_load, :cluster_failover and :cluster_full are the other tiers of D-183, run the same way
# in CI's full run. :public_certificates tests (#1195) need a cluster too, and switch its
# installation to public certificates for as long as they run, so they run on a cluster of their
# own, with `mix test --only public_certificates --timeout 1200000`, which gives each module's
# restore the time a helm rollback takes (#1447). They pull acme-dns's private image with the cluster's
# `ehos-system/ehos-pull-credential` (#1236), which must read ghcr.io/empoweredhouse/acme-dns.
# :known_defect tests assert correct behaviour the code does not have yet; they stay visible and
# run with `mix test --include known_defect`. Tests proving a property or failure mode from
# docs/TESTING.md carry `@tag evidence: "FM-16"` so the evidence record can list them.
ExUnit.configure(
  exclude: [
    :cluster,
    :cluster_load,
    :cluster_failover,
    :cluster_full,
    :public_certificates,
    :known_defect
  ]
)

# Stage 7's and Stage 16's closing tests download ehosctl's release with the token in
# EHOSCTL_RELEASE_TOKEN when it is not in _build/ehosctl yet (CI fetches it before, and gives the
# tests no token, #867): it is taken out of the environment here, before any test starts a
# process that would inherit it.
:ok = Ehos.Ehosctl.take_release_token()
# #960: a message a test waits for (assert_receive, assert_patch, assert_redirect) waits a second,
# not ExUnit's 100 ms: on a machine running several suites at once, a LiveView's answer to a
# broadcast took longer. A test that gets it is no slower; refute_receive keeps its own 100 ms.
ExUnit.start(assert_receive_timeout: 1_000)
Ecto.Adapters.SQL.Sandbox.mode(Ehos.Repo, :manual)
# #1418, #1423: two runs on one test database deadlock with each other; the second waits.
:ok = Ehos.TestRunLock.take!()
# #771: an async test inserting a shared fixture's application outside its group fails.
Ehos.ApplicationGroups.attach()

# D-110: the node's key cache fetches GitHub's keys from the tests' own, served by this process,
# which lives as long as the run, so no test that ends takes the stub away from it. The run's key
# is made here, before any test, so two tests never make two.
_key = Ehos.GitHubTokenFixtures.key()
:ok = Ehos.GitHubTokenFixtures.serve_keys()
