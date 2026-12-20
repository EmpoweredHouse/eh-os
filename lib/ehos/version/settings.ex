defmodule Ehos.Version.Settings do
  @moduledoc """
  The build's own settings, as `config/runtime.exs` sets them from `Ehos.Version.from_env!/1`: the
  commit the image was built from (D-91) and the digest of the image the governance plane runs
  (D-249).

  A test that needs another commit stubs `Ehos.Version.SettingsMock`; `Ehos.DataCase` stubs it
  with `Ehos.Version.SettingsImpl` for the rest (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.Version.Settings, impl: …`.
  """

  @doc "The commit the image was built from, `EHOS_COMMIT`, or `nil` where its build gave none."
  @callback commit() :: String.t() | nil

  @doc """
  The digest of the image the governance plane runs, `EHOS_IMAGE_DIGEST`, or `nil` in a process
  other than the governance plane's, such as the operator, or in one started without the chart.
  """
  @callback image_digest() :: String.t() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Version.SettingsImpl do
  @moduledoc "The build's settings `config/runtime.exs` set, from `config :ehos, Ehos.Version`."

  @behaviour Ehos.Version.Settings

  @impl true
  def commit, do: setting(:commit)

  @impl true
  def image_digest, do: setting(:image_digest)

  defp setting(key), do: :ehos |> Application.fetch_env!(Ehos.Version) |> Keyword.fetch!(key)
end
