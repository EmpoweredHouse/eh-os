defmodule Ehos.DNS do
  @moduledoc """
  Asks DNS what a name holds, as a way out, so a test says what a name resolves to and resolves
  nothing (`Ehos.DNSMock`, D-160). The implementation is `Ehos.DNSImpl`, chosen at compile time
  with `config :ehos, Ehos.DNS, impl: …`.
  """

  use Boundary

  @typedoc "What an answer holds: an address, or the name an alias on the way leads to."
  @type answer :: :inet.ip_address() | String.t()

  @doc """
  What the answer for `name`'s records of `type` holds: its addresses, and the names of the aliases
  (CNAME) on the way, each as DNS writes it. Nothing when the name resolves to nothing, or is not
  answered within `timeout_ms`, its retries included.
  """
  @callback answers(name :: String.t(), type :: :a | :aaaa, timeout_ms :: pos_integer()) ::
              [answer()]

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DNSImpl do
  @moduledoc "Resolves with `:inet_res`, through the resolvers the node is configured with."

  @behaviour Ehos.DNS

  @impl true
  def answers(name, type, timeout_ms) do
    case :inet_res.resolve(String.to_charlist(name), :in, type, [], timeout_ms) do
      {:ok, message} ->
        for record <- :inet_dns.msg(message, :anlist),
            :inet_dns.rr(record, :type) in [type, :cname],
            do: answer(:inet_dns.rr(record, :data))

      {:error, _reason} ->
        []
    end
  end

  defp answer(address) when is_tuple(address), do: address
  defp answer(alias_name), do: to_string(alias_name)
end
