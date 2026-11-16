defmodule Ehos.Keeper.Pods do
  @moduledoc """
  Gives the addresses of every pod of an instance, from DNS: the instance's headless Service
  answers one address per pod, ready or not (D-178). The keeper holds no access to the cluster's
  API to ask it otherwise.

  The implementation is chosen at compile time with `config :ehos, Ehos.Keeper.Pods, impl: …`.
  """

  @doc """
  The IPv4 addresses `name` resolves to, through the pod's resolver and its search domains; an
  error where the name does not resolve, which leaves the keeper's connections as they are.
  """
  @callback addresses(name :: String.t()) :: {:ok, [:inet.ip4_address()]} | {:error, atom()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Keeper.PodsImpl do
  @moduledoc """
  Resolves through `inet`'s `getaddrs`, bounded to 2 seconds, as the pod's resolver and `/etc/resolv.conf` say, with no
  cache of its own.
  """

  @behaviour Ehos.Keeper.Pods

  @impl true
  def addresses(name) do
    # Bounded below the keeper's interval, so a resolver that hangs holds no sweep for long.
    case :inet.getaddrs(String.to_charlist(name), :inet, 2_000) do
      {:ok, addresses} -> {:ok, addresses |> Enum.uniq() |> Enum.sort()}
      {:error, reason} -> {:error, reason}
    end
  end
end
