defmodule Ehos.Cluster.SecretStoreSettings do
  @moduledoc """
  How this node reaches OpenBao (D-99), as `config/runtime.exs` sets it in a release from
  `EHOS_SECRETS_URL`, `EHOS_SECRETS_ROLE`, `EHOS_SECRETS_CA_FILE` and `EHOS_SECRETS_TOKEN_FILE`:
  its address, the role it logs in as, the CA its certificate is held to, and the token the chart
  mounts. `nil` where it reaches none, and then secrets are neither set nor given.

  A test stubs `Ehos.Cluster.SecretStoreSettingsMock` with an OpenBao of its own (`Ehos.OpenBao`);
  `Ehos.SettingsStubs.real/0` stubs it with `Ehos.Cluster.SecretStoreSettingsImpl` for the rest
  (D-160). The implementation is chosen at compile time with `config :ehos,
  Ehos.Cluster.SecretStoreSettings, impl: …`.
  """

  @typedoc "OpenBao's address, the role, the CA's file (`nil`: the image's trust store) and the token's file."
  @type openbao :: %{
          url: String.t(),
          role: String.t(),
          ca_file: Path.t() | nil,
          token_file: Path.t()
        }

  @doc "How this node reaches OpenBao, or `nil` where it reaches none."
  @callback openbao() :: openbao() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Cluster.SecretStoreSettingsImpl do
  @moduledoc "How this node reaches OpenBao, from `config :ehos, Ehos.Cluster.SecretStore, openbao: …`."

  @behaviour Ehos.Cluster.SecretStoreSettings

  @impl true
  def openbao,
    do: :ehos |> Application.fetch_env!(Ehos.Cluster.SecretStore) |> Keyword.fetch!(:openbao)
end
