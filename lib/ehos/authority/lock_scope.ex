defmodule Ehos.Authority.LockScope do
  @moduledoc """
  Whether role bindings' lock (D-47) is each database connection's own, in a build compiled with
  `config :ehos, Ehos.Authority, bindings_lock: :per_connection`, as the tests' is (#553): each
  test's sandboxed transaction sees no other's, so one lock for all would only make them wait.
  A release is compiled without it, takes the one lock for the installation, and never asks this.

  A test outside the sandbox, whose transactions do see each other, takes the installation's one
  lock again by stubbing `Ehos.Authority.LockScopeMock` (`Ehos.Unboxed.global_bindings_lock/1`);
  `Ehos.SettingsStubs.real/0` stubs it with `Ehos.Authority.LockScopeImpl` for the rest (D-160).
  The implementation is chosen at compile time with `config :ehos, Ehos.Authority.LockScope,
  impl: …`.
  """

  @doc "Whether the lock is the connection's own, rather than the installation's one."
  @callback per_connection?() :: boolean()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Authority.LockScopeImpl do
  @moduledoc "Each connection's own, as the build compiled with `:per_connection` asks."

  @behaviour Ehos.Authority.LockScope

  @impl true
  def per_connection?, do: true
end
