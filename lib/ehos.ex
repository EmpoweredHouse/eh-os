defmodule Ehos do
  @moduledoc """
  The core of EHOS: its data and the contexts that define its domain, independent of any
  interface that exposes them.

  Each context is a boundary of its own inside this one: its `deps:` are the contexts it calls,
  besides `Ehos.Cluster`, which each inherits from here, and its `exports:` the modules other
  code may name besides its root. The contexts are layered, so a context depends only on those
  below it, from `Ehos.Repo`, `Ehos.Clock`, `Ehos.Console`, `Ehos.SignInSessions`, `Ehos.Authority`
  and `Ehos.Audit` at the bottom to `Ehos.Promotions`, `Ehos.SignIn`, `Ehos.Review` and
  `Ehos.EnvironmentLifecycle` at the top, with `Ehos.Principals` above every kind of principal.
  No context lists `dirty_xrefs:`, so a call or a struct that runs against that order does not
  compile. A context that needs a fact of one above it asks through a protocol of its own,
  which the context above implements (`Ehos.Audit.Actor`, `Ehos.Authority.Holder`,
  `Ehos.Authority.Delegate`), or takes a function from the caller that gives it
  (`Ehos.Secrets.delete/5`). `boundary` does not check a module named only as an alias, such as a
  schema in `belongs_to` or a type in a `@spec`, nor one passed as a value: a query on a table of a
  context above names the table, not its schema. The modules here, such as `Ehos.Release` and an
  `XImpl` named at this level, may use what any context exports.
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
      Applications.EhosYaml.Service,
      Applications.Manifest.NewerVersion,
      Applications.ManifestVersion,
      Audit,
      Audit.Event,
      Audit.NewerDatabase,
      Audit.NewerDatabaseLog,
      DataAccess,
      DataAccess.GatewayTokens,
      DataAccess.Session,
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
      Domains,
      Domains.Checker,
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
      Services.Agreement,
      Services.Agreements,
      Resources,
      Resources.Binding,
      Resources.Check,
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
