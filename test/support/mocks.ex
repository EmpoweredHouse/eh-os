# Every mock of eh-os's tests (D-160), each held by Hammox to the types of the behaviour it
# replaces. Compiled with the code under test/support, so a behaviour read at compile time
# (`Ehos.SignIn.Clients`) finds its mock already defined.
Hammox.defmock(Ehos.HealthMock, for: Ehos.Health)
Hammox.defmock(Ehos.SignIn.ClientsMock, for: Ehos.SignIn.Clients)
Hammox.defmock(Ehos.Environments.ClusterMock, for: Ehos.Environments.Cluster)
Hammox.defmock(Ehos.Installation.ClusterMock, for: Ehos.Installation.Cluster)
Hammox.defmock(Ehos.Deployments.ClusterMock, for: Ehos.Deployments.Cluster)
Hammox.defmock(Ehos.Operator.KubeMock, for: Ehos.Operator.Kube)
