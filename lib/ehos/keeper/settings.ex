defmodule Ehos.Keeper.Settings do
  @moduledoc """
  The keeper's settings, as the chart gives them in its variables (D-171, D-178): the managed
  instances it keeps, and the directory each instance's client certificate and server CA are
  mounted under, `<certificates>/<instance>/` with `tls.crt`, `tls.key` and `ca.crt`.

  The interval of a sweep and its waits are fixed here, not set by the chart: a sweep every 5
  seconds, a connection given 3 seconds to sign in, and each statement 3 seconds.
  """

  @enforce_keys [:instances, :certificates]
  defstruct [
    :instances,
    :certificates,
    interval: 5_000,
    connect_timeout: 3_000,
    statement_timeout: 3_000
  ]

  @typedoc "The keeper's settings: the times in milliseconds."
  @type t :: %__MODULE__{
          instances: [String.t()],
          certificates: Path.t(),
          interval: pos_integer(),
          connect_timeout: pos_integer(),
          statement_timeout: pos_integer()
        }

  # An instance's name as the chart takes it (dataResources.postgres[].name).
  @instance ~r/\A[a-z]([-a-z0-9]{0,48}[a-z0-9])?\z/

  @doc """
  Reads the settings from `env`, the process environment's map: `EHOS_KEEPER_INSTANCES`, the
  instances' names separated by commas, and `EHOS_KEEPER_CERTIFICATES`, an absolute directory.
  Refuses a value it cannot read, and names the variable, never its value.

      iex> Ehos.Keeper.Settings.from_env(%{
      ...>   "EHOS_KEEPER_INSTANCES" => "shared,trial",
      ...>   "EHOS_KEEPER_CERTIFICATES" => "/etc/ehos/keeper"
      ...> })
      {:ok, %Ehos.Keeper.Settings{instances: ["shared", "trial"], certificates: "/etc/ehos/keeper"}}
  """
  @spec from_env(%{optional(String.t()) => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, instances} <- instances(env["EHOS_KEEPER_INSTANCES"]),
         {:ok, certificates} <- certificates(env["EHOS_KEEPER_CERTIFICATES"]) do
      {:ok, %__MODULE__{instances: instances, certificates: certificates}}
    end
  end

  defp instances(value) when is_binary(value) do
    names = String.split(value, ",", trim: true)

    cond do
      names == [] ->
        {:error, "EHOS_KEEPER_INSTANCES names no instance"}

      not Enum.all?(names, &(&1 =~ @instance)) ->
        {:error, "EHOS_KEEPER_INSTANCES must be instances' names, separated by commas"}

      length(Enum.uniq(names)) != length(names) ->
        {:error, "EHOS_KEEPER_INSTANCES names an instance twice"}

      true ->
        {:ok, names}
    end
  end

  defp instances(nil), do: {:error, "EHOS_KEEPER_INSTANCES is not set"}

  defp certificates("/" <> _rest = path), do: {:ok, path}
  defp certificates(nil), do: {:error, "EHOS_KEEPER_CERTIFICATES is not set"}

  defp certificates(_path),
    do: {:error, "EHOS_KEEPER_CERTIFICATES must be an absolute directory"}

  @doc """
  The headless Service that gives every pod of `instance` (D-178): `ehos-pods-<instance>`, in the
  keeper's own namespace.
  """
  @spec pods_service(String.t()) :: String.t()
  def pods_service(instance), do: "ehos-pods-" <> instance

  @doc """
  The name each pod's server certificate is checked against: `<instance>-r`, which the
  certificate of every pod of the instance holds, since the keeper connects by address.
  """
  @spec server_name(String.t()) :: String.t()
  def server_name(instance), do: instance <> "-r"

  @doc "The directory with `instance`'s client certificate, its key and the server CA."
  @spec certificate_dir(t(), String.t()) :: Path.t()
  def certificate_dir(%__MODULE__{certificates: certificates}, instance),
    do: Path.join(certificates, instance)
end
