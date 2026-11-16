defmodule Ehos.DataAccess.Settings do
  @moduledoc """
  What the chart says of the data a session reaches: the namespace the instances run in, and the
  data CA's certificate, which a client keeps and verifies each instance against (D-149, D-179).

  A test that needs another value stubs `Ehos.DataAccess.SettingsMock`; `Ehos.DataCase` stubs it
  with `Ehos.DataAccess.SettingsImpl` for the rest (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.DataAccess.Settings, impl: …`.
  """

  @doc "The namespace of the data instances, `ehos-data` in every installation the chart makes."
  @callback data_namespace() :: String.t()

  @doc """
  The data CA's certificate in PEM, read when asked, so a renewed one is served without a
  restart; `{:error, :missing}` when the installation gives none.
  """
  @callback data_ca() :: {:ok, String.t()} | {:error, :missing}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DataAccess.SettingsImpl do
  @moduledoc """
  What the configuration set, `config :ehos, Ehos.DataAccess, data_namespace: …, data_ca_file: …`,
  from `Ehos.DataAccess.from_env!/1`. The CA's file is the trust bundle the chart mounts.
  """

  @behaviour Ehos.DataAccess.Settings

  @impl true
  def data_namespace, do: setting(:data_namespace)

  @impl true
  def data_ca do
    with path when is_binary(path) <- setting(:data_ca_file),
         {:ok, pem} <- File.read(path) do
      {:ok, pem}
    else
      _missing -> {:error, :missing}
    end
  end

  defp setting(key), do: :ehos |> Application.fetch_env!(Ehos.DataAccess) |> Keyword.get(key)
end
