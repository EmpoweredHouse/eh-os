defmodule Ehos.DataAccess.Settings do
  @moduledoc """
  What the chart says of the data a session reaches: the namespace the instances run in, the data
  CA's certificate, which a client keeps and verifies each instance against (D-149, D-179), the
  gateway CA's, which it keeps and verifies the data gateway against (D-181), and how long a role
  binding to a production environment's data lasts (D-203).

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

  @doc "The gateway CA's certificate in PEM, read when asked; `{:error, :missing}` when none."
  @callback gateway_ca() :: {:ok, String.t()} | {:error, :missing}

  @typedoc """
  How long a role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment
  lasts, in seconds: when its binder gives no time, and at most.
  """
  @type production_binding :: %{default_duration: pos_integer(), max_duration: pos_integer()}

  @doc "How long a role binding to a production environment's data lasts, as the chart says."
  @callback production_binding() :: production_binding()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DataAccess.SettingsImpl do
  @moduledoc """
  What the configuration set, `config :ehos, Ehos.DataAccess, data_namespace: …, data_ca_file: …,
  gateway_ca_file: …, production_binding: …`, from `Ehos.DataAccess.from_env!/1`. The files are the certificates the
  chart mounts.
  """

  @behaviour Ehos.DataAccess.Settings

  @impl true
  def data_namespace, do: setting(:data_namespace)

  @impl true
  def data_ca, do: read(:data_ca_file)

  @impl true
  def gateway_ca, do: read(:gateway_ca_file)

  @impl true
  def production_binding,
    do: :ehos |> Application.fetch_env!(Ehos.DataAccess) |> Keyword.fetch!(:production_binding)

  # The path is the chart's mount, from the release's configuration, never anything a request names.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(key) do
    with path when is_binary(path) <- setting(key),
         {:ok, pem} <- File.read(path) do
      {:ok, pem}
    else
      _missing -> {:error, :missing}
    end
  end

  defp setting(key), do: :ehos |> Application.fetch_env!(Ehos.DataAccess) |> Keyword.get(key)
end
