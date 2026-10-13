defmodule Ehos do
  @moduledoc """
  The core of EHOS: its data and the contexts that define its domain, independent of any
  interface that exposes them.
  """

  use Boundary,
    deps: [Ehos.Cluster],
    exports: [
      Accounts,
      Accounts.Person,
      Accounts.Principal,
      Accounts.Scope,
      Agents,
      Agents.Agent,
      Applications,
      Applications.Application,
      Applications.EhosYaml,
      Applications.ManifestVersion,
      Audit,
      Audit.Event,
      Authority,
      Credentials,
      Credentials.Keys,
      Deployments,
      Deployments.Poller,
      Environments,
      Environments.Environment,
      Health,
      Installation,
      Mailer,
      People.Agreement,
      People.Agreements,
      RateLimit,
      Repo,
      Resources,
      Resources.Binding,
      Resources.Resource,
      SignIn,
      SignIn.Agreement,
      SignIn.Agreements,
      SignIn.Client,
      SignIn.Clients,
      SignIn.Pruner,
      SignIn.Terminals,
      Telemetry,
      Role,
      RoleBindings,
      Text,
      Version,
      Workloads,
      Workloads.Workload
    ]
end
