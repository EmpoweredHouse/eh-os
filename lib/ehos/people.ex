defmodule Ehos.People do
  @moduledoc """
  The company's people as applications read them: the agreements that let an application's
  workload read people, in one environment (D-81). `Ehos.People.Agreements` holds them.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.Workloads
    ],
    exports: [Agreement, Agreements]
end
