defmodule Ehos.Licensing.ReleaseBuild do
  @moduledoc """
  The check `Ehos.Licensing.Release` makes when it compiles (D-247): a build for production uses
  `Ehos.Licensing.ReleaseImpl`, the release's own keys and features, and no other implementation.
  """

  @doc """
  `:ok` unless `env` is `:prod` and `impl` is not `Ehos.Licensing.ReleaseImpl`, which raises a
  `CompileError` that names the setting.
  """
  @spec check!(atom(), module()) :: :ok
  def check!(:prod, Ehos.Licensing.ReleaseImpl), do: :ok

  def check!(:prod, impl) do
    raise CompileError,
      description:
        "config :ehos, Ehos.Licensing.Release, impl: #{inspect(impl)} in a production build: " <>
          "a release trusts only Ehos.Licensing.ReleaseImpl"
  end

  def check!(_env, _impl), do: :ok
end
