Mox.defmock(Ehos.Dev.CommandRunnerMock, for: EhosPlatform.CommandRunner)
Mox.defmock(Ehos.Dev.ClockMock, for: EhosPlatform.Clock)
Mox.defmock(Ehos.HealthMock, for: Ehos.Health)
Mox.defmock(Ehos.Operator.KubeMock, for: Ehos.Operator.Kube)
Mox.defmock(Ehos.Environments.ClusterMock, for: Ehos.Environments.Cluster)
Mox.defmock(Ehos.Installation.ClusterMock, for: Ehos.Installation.Cluster)
Mox.defmock(Ehos.Deployments.ClusterMock, for: Ehos.Deployments.Cluster)

# What the operator makes for every environment, from the chart's defaults, as the chart hands them
# to the operator's pod (EHOS_ENVIRONMENT_SETTINGS).
environments =
  "deploy/charts/ehos/values.yaml" |> YamlElixir.read_from_file!() |> Map.fetch!("environments")

ephemeral = environments["ephemeral"]

{:ok, environment_settings} =
  environments
  |> Map.take([
    "quota",
    "limits",
    "ingressController",
    "dns",
    "databaseRoles",
    "ingress",
    "tmpSizeLimit"
  ])
  # What the chart derives from governance.host, governance.url and environments.caCertificate,
  # and the ephemeral settings, whose empty ceiling is production's quota (D-98).
  |> Map.merge(%{
    "domain" => "ehos.localhost",
    "issuer" => "https://ehos.localhost",
    "ehosCa" => true,
    # D-113: the chart's defaults, D-66's limits.
    "signIn" => %{"absolute" => 43_200, "idle" => 3_600},
    # D-143 (#1039): the chart's classes, templates/priority-classes.yaml.
    "priorityClasses" => %{"production" => "ehos-production", "ephemeral" => "ehos-ephemeral"},
    # D-143: each key the ceiling leaves out at the quota's value, as the chart renders it.
    "ceiling" => Map.merge(environments["quota"], environments["ceiling"] || %{}),
    "ephemeral" => %{
      "quota" => ephemeral["quota"],
      "limits" => ephemeral["limits"],
      "ceiling" =>
        if(ephemeral["ceiling"] == %{}, do: environments["quota"], else: ephemeral["ceiling"])
    }
  })
  |> Jason.encode!()
  |> Ehos.Operator.Environment.settings(
    {"ehos-system", "ehos-operator"},
    "ehos-operator-namespace",
    "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("e", 64)
  )

Application.put_env(
  :ehos,
  Ehos.Operator,
  Keyword.put(Application.get_env(:ehos, Ehos.Operator, []), :environment, environment_settings)
)

# :cluster tests need a running local cluster and run with `mix test --only cluster`.
# :public_certificates tests (#1195) need one too, and switch its installation to public
# certificates for as long as they run, so they run after the others, with
# `mix test --only public_certificates`.
# :known_defect tests assert correct behaviour the code does not have yet; they stay visible and
# run with `mix test --include known_defect`. Tests proving a property or failure mode from
# docs/TESTING.md carry `@tag evidence: "FM-16"` so the evidence record can list them.
ExUnit.configure(exclude: [:cluster, :public_certificates, :known_defect])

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
# #771: an async test inserting a shared fixture's application outside its group fails.
Ehos.ApplicationGroups.attach()

# D-110: the node's key cache fetches GitHub's keys from the tests' own, served by this process,
# which lives as long as the run, so no test that ends takes the stub away from it. The run's key
# is made here, before any test, so two tests never make two.
_key = Ehos.GitHubTokenFixtures.key()
Req.Test.stub(Ehos.DeploymentIdentities.GitHubKeys, &Ehos.GitHubTokenFixtures.serve_jwks/1)

:ok =
  Req.Test.allow(
    Ehos.DeploymentIdentities.GitHubKeys,
    self(),
    Process.whereis(Ehos.DeploymentIdentities.GitHubKeys)
  )
