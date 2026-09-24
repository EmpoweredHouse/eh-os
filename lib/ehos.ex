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
      Authority,
      Environments,
      Health,
      Mailer,
      Repo,
      Role
    ]
end
