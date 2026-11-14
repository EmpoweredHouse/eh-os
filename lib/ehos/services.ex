defmodule Ehos.Services do
  @moduledoc """
  The utility services applications call (D-175): `Ehos.Services.Agreements` records which
  application may call which utility service in an environment, and says which service agreements
  hold, which the deployments' writer adds to the cluster's objects. A utility service itself is an
  application of its own kind, `Ehos.Applications`'.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Cluster,
      Ehos.Environments,
      Ehos.Principals,
      Ehos.Repo,
      Ehos.Workloads
    ],
    exports: [Agreement, Agreements]
end
