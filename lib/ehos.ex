defmodule Ehos do
  @moduledoc """
  The core of EHOS: its data and the contexts that define its domain, independent of any
  interface that exposes them.

  Each context is a boundary of its own inside this one: its `deps:` are the contexts it calls,
  besides `Ehos.Cluster`, which each inherits from here, and its `exports:` the modules other
  code may name besides its root. The contexts are layered, so a context depends only on those
  below it, from `Ehos.Repo`, `Ehos.Clock`, `Ehos.Console`, `Ehos.SignInSessions`, `Ehos.Authority`
  and `Ehos.Audit` at the bottom to `Ehos.Promotions`, `Ehos.SignIn`, `Ehos.Review` and
  `Ehos.EnvironmentLifecycle` at the top. A call or a struct that runs against that order
  is listed in the context's `dirty_xrefs:`, which the compiler does not check and fails once the
  reference is gone; each of them is moved to the context that answers its question (#1249).
  `boundary` does not check a module named only as an alias, such as a schema in `belongs_to` or
  a type in a `@spec`. The modules here, such as `Ehos.Release` and an `XImpl` named at this
  level, may use what any context exports.
  """

  use Boundary,
    deps: [Ehos.Cluster],
    exports: [
      Accounts,
      Accounts.Person,
      Accounts.Scope,
      Agents,
      Agents.Agent,
      Applications,
      Applications.Application,
      Applications.EhosYaml,
      Applications.EhosYaml.Compute,
      Applications.EhosYaml.Mail,
      Applications.Manifest.NewerVersion,
      Applications.ManifestVersion,
      Audit,
      Audit.Event,
      Authority,
      Authority.Principal,
      Builds,
      Builds.Build,
      Builds.Expirer,
      Bundle,
      Clock,
      Credentials,
      Credentials.Keys,
      DeploymentIdentities,
      DeploymentIdentities.DeploymentIdentity,
      DeploymentIdentities.GitHubAccount,
      DeploymentIdentities.GitHubAccounts,
      Deployments,
      Deployments.Poller,
      Deployments.Promotion,
      EnvironmentLifecycle,
      EnvironmentLifecycle.Expirer,
      Environments,
      Environments.Environment,
      Environments.Ephemeral,
      Environments.Quotas,
      Environments.Template,
      Environments.TemplateBinding,
      Environments.TemplatePeopleAgreement,
      Environments.TemplateRoleEntry,
      Environments.Templates,
      Grants,
      Health,
      Installation,
      Installation.Domain,
      Installation.Domain.Checker,
      Landscape,
      Mailer,
      Mail,
      Mail.Agreement,
      Mail.Agreements,
      People,
      People.Agreement,
      People.Agreements,
      Principals,
      Promotions,
      RateLimit,
      Secrets,
      Resources,
      Resources.Binding,
      Resources.Resource,
      Review,
      SignIn,
      SignIn.Agreement,
      SignIn.Agreements,
      SignIn.Client,
      SignIn.Clients,
      SignIn.Pruner,
      SignIn.Terminals,
      Telemetry,
      TemplateEntries,
      Role,
      RoleBindings,
      Text,
      Version,
      Workloads,
      Workloads.Workload
    ]
end
