# The mocks of eh-os's tests (D-160), each held by Hammox to the types of the behaviour it
# replaces. The developer tools' own are in tools/ehos_dev/test/support/mocks.ex (D-159).
# Compiled with the code under test/support, so a behaviour read at compile time
# (`Ehos.SignIn.Clients`) finds its mock already defined.
Hammox.defmock(Ehos.HealthMock, for: Ehos.Health)
Hammox.defmock(Ehos.SignIn.ClientsMock, for: Ehos.SignIn.Clients)
Hammox.defmock(Ehos.Environments.ClusterMock, for: Ehos.Environments.Cluster)
Hammox.defmock(Ehos.Installation.ClusterMock, for: Ehos.Installation.Cluster)
Hammox.defmock(Ehos.Deployments.ClusterMock, for: Ehos.Deployments.Cluster)
Hammox.defmock(Ehos.DataAccess.ClusterMock, for: Ehos.DataAccess.Cluster)
Hammox.defmock(Ehos.DataAccess.SettingsMock, for: Ehos.DataAccess.Settings)
Hammox.defmock(Ehos.Operator.KubeMock, for: Ehos.Operator.Kube)
Hammox.defmock(Ehos.Cluster.ClientMock, for: Ehos.Cluster.Client)
Hammox.defmock(Ehos.Operator.JobEnvironmentMock, for: Ehos.Operator.JobEnvironment)
Hammox.defmock(Ehos.DNSMock, for: Ehos.DNS)
Hammox.defmock(Ehos.RateLimitMock, for: Ehos.RateLimit)
Hammox.defmock(Ehos.ClockMock, for: Ehos.Clock)
Hammox.defmock(Ehos.Cluster.SecretStoreMock, for: Ehos.Cluster.SecretStore)
Hammox.defmock(Ehos.Telemetry.StoreMock, for: Ehos.Telemetry.Store)
Hammox.defmock(Ehos.Mailer.SettingsMock, for: Ehos.Mailer.Settings)
Hammox.defmock(Ehos.Mailer.DeliveryMock, for: Ehos.Mailer.Delivery)
Hammox.defmock(Ehos.Environments.SettingsMock, for: Ehos.Environments.Settings)
Hammox.defmock(Ehos.SignIn.SettingsMock, for: Ehos.SignIn.Settings)
Hammox.defmock(Ehos.Installation.SettingsMock, for: Ehos.Installation.Settings)
Hammox.defmock(Ehos.Console.SettingsMock, for: Ehos.Console.Settings)
Hammox.defmock(Ehos.Version.SettingsMock, for: Ehos.Version.Settings)
Hammox.defmock(Ehos.Version.HistoryMock, for: Ehos.Version.History)
Hammox.defmock(Ehos.Credentials.SettingsMock, for: Ehos.Credentials.Settings)
Hammox.defmock(Ehos.Telemetry.SettingsMock, for: Ehos.Telemetry.Settings)
Hammox.defmock(Ehos.Operator.SettingsMock, for: Ehos.Operator.Settings)
Hammox.defmock(Ehos.Keeper.PodsMock, for: Ehos.Keeper.Pods)
Hammox.defmock(Ehos.Keeper.PostgresMock, for: Ehos.Keeper.Postgres)
Hammox.defmock(Ehos.Authority.LockScopeMock, for: Ehos.Authority.LockScope)
Hammox.defmock(EhosWeb.SettingsMock, for: EhosWeb.Settings)
Hammox.defmock(Ehos.Cluster.SecretStoreSettingsMock, for: Ehos.Cluster.SecretStoreSettings)

Hammox.defmock(Ehos.DeploymentIdentities.GitHubJWKSMock,
  for: Ehos.DeploymentIdentities.GitHubJWKS
)
