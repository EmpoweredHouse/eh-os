defmodule Ehos do
  @moduledoc """
  The core of EHOS: its data and the contexts that define its domain, independent of any
  interface that exposes them.
  """

  use Boundary,
    deps: [],
    exports: [
      Accounts,
      Accounts.Person,
      Accounts.Principal,
      Accounts.Scope,
      Applications,
      Applications.Application,
      Applications.ManifestVersion,
      Authority,
      Environments,
      Environments.Environment,
      Health,
      Mailer,
      Repo,
      Role
    ]
end
