defmodule Ehos.Licensing.Release do
  @moduledoc """
  What this release of EHOS carries for its licenses (D-212): the keys that may sign one and what
  it revokes (`Ehos.Licensing.Keys`), and the names of the Enterprise features it knows, so a name
  in a license that the release does not know turns nothing on.

  A test that installs a license signed with a key of its own stubs `Ehos.Licensing.ReleaseMock`;
  `Ehos.DataCase` stubs it with `Ehos.Licensing.ReleaseImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Licensing.Release, impl: …`.
  """

  @doc "The keys that may sign a license, and the keys and licenses the release revokes."
  @callback keys() :: Ehos.Licensing.Keys.t()

  @doc """
  The names of the Enterprise features this release knows. A feature's record adds its name, which
  is never reused or renamed.
  """
  @callback features() :: [String.t()]

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Licensing.ReleaseImpl do
  @moduledoc "The release's own file, as the node loaded it at start, and its features: none yet."

  @behaviour Ehos.Licensing.Release

  alias Ehos.Licensing.Keys

  @impl true
  def keys, do: Keys.get()

  @impl true
  def features, do: []
end
