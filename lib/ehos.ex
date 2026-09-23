defmodule Ehos do
  @moduledoc """
  The core of EHOS: its data and the contexts that define its domain, independent of any
  interface that exposes them.
  """

  use Boundary, deps: [], exports: [Health, Mailer, Repo, Role]
end
