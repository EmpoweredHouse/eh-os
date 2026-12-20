defmodule Ehos.Licensing.Release do
  @moduledoc """
  What this release of EHOS carries for its licenses (D-212): the keys that may sign one and what
  it revokes (`Ehos.Licensing.Keys`), and the Enterprise features it knows
  (`Ehos.Licensing.Features`), so a name in a license that the release does not know turns nothing
  on.

  A test that installs a license signed with a key of its own stubs `Ehos.Licensing.ReleaseMock`;
  `Ehos.DataCase` stubs it with `Ehos.Licensing.ReleaseImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Licensing.Release, impl: …`,
  and a build with `MIX_ENV=prod` fails unless it is `Ehos.Licensing.ReleaseImpl` (D-247): only the
  release's own keys turn a feature on.
  """

  @doc "The keys that may sign a license, and the keys and licenses the release revokes."
  @callback keys() :: Ehos.Licensing.Keys.t()

  @doc """
  The Enterprise features this release knows. A feature's record adds its entry to
  `priv/licensing/features.json`, whose name is never reused or renamed.
  """
  @callback features() :: [Ehos.Licensing.Feature.t()]

  alias Ehos.Licensing.ReleaseBuild

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  # D-247: a release trusts only its own keys and features, so a production build that names
  # another implementation, such as the tests' mock and its keys, does not build.
  :ok = ReleaseBuild.check!(Mix.env(), @impl_module)

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Licensing.ReleaseImpl do
  @moduledoc """
  The release's own files: its keys, as the node loaded them at start, and the features of
  `priv/licensing/features.json`, as `Ehos.Licensing.Features` compiled them.
  """

  @behaviour Ehos.Licensing.Release

  alias Ehos.Licensing.{Features, Keys}

  @impl true
  def keys, do: Keys.get()

  @impl true
  def features, do: Features.all()
end
