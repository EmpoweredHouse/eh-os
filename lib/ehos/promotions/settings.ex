defmodule Ehos.Promotions.Settings do
  @moduledoc """
  The installation's promotion settings, as `config/runtime.exs` sets them from
  `Ehos.Promotions.from_env!/1`: whether four eyes holds (D-105, D-128).

  A test that needs four eyes off stubs `Ehos.Promotions.SettingsMock` to say so; `Ehos.DataCase`
  stubs it on for the rest, since the tests of promotion prove four eyes (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Promotions.Settings, impl: …`.
  """

  @doc "Whether a promotion waits for someone other than its requester to approve it."
  @callback four_eyes?() :: boolean()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Promotions.SettingsImpl do
  @moduledoc "The promotion settings `config/runtime.exs` set, from `config :ehos, Ehos.Promotions`."

  @behaviour Ehos.Promotions.Settings

  @impl true
  def four_eyes?,
    do: :ehos |> Application.fetch_env!(Ehos.Promotions) |> Keyword.fetch!(:four_eyes)
end
