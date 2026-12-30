defmodule Ehos.Role do
  @moduledoc """
  The role an EHOS node runs in (D-26).

  One image runs either as the **governance plane** — the console, the API and the database behind
  them — as the **operator**, which realises EHOS's cluster objects and opens no port, or as the
  **keeper**, which ends database sessions' connections on the data instances and has no access to
  the cluster's API (D-171), or as the **data gateway**, which carries people's database sessions to
  the instances and holds nothing that opens them (D-149), or as the **data relay**, which carries
  the gateway's connections to the instances from inside their namespace (D-194), or as the **bus
  proxy**, which holds one application's NATS user in one environment and checks what it publishes
  and fetches (D-206), or as the **MCP server**, through which a person reaches applications from an
  AI assistant and which holds no key and no database connection (D-214), or as the **`ei` role**,
  through which a recipient reads the exported views of production applications and which holds no
  signing key and no database connection. A node never runs two: the separation between them is enforced by the
  cluster through different service accounts, and it only means something if each process holds
  just one of them.

  The role comes from the `EHOS_ROLE` environment variable, read in `config/runtime.exs`.
  """

  use Boundary

  @typedoc "What a node runs as."
  @type t :: :governance | :operator | :keeper | :gateway | :relay | :bus_proxy | :mcp | :ei

  @roles %{
    "governance" => :governance,
    "operator" => :operator,
    "keeper" => :keeper,
    "gateway" => :gateway,
    "relay" => :relay,
    "bus-proxy" => :bus_proxy,
    "mcp" => :mcp,
    "ei" => :ei
  }

  @doc """
  Returns the role named by the value of `EHOS_ROLE`, for the given configuration environment.

  In production the variable is required (an empty value counts as unset), because guessing a role for a workload in a cluster would
  hide a misconfigured deployment. Elsewhere an unset variable means `:governance`, the role a
  developer works in.

      iex> Ehos.Role.from_env("operator", :prod)
      :operator

      iex> Ehos.Role.from_env(nil, :dev)
      :governance

  Raises `ArgumentError` with the accepted values when the value is unknown, or unset in production.
  """
  @spec from_env(String.t() | nil, atom()) :: t()
  # An empty value, as `EHOS_ROLE=` in a manifest produces, is the same as no value.
  def from_env("", config_env), do: from_env(nil, config_env)

  def from_env(nil, :prod) do
    raise ArgumentError, "EHOS_ROLE must be set in production to one of: #{accepted()}"
  end

  def from_env(nil, _config_env), do: :governance

  def from_env(value, _config_env) do
    case Map.fetch(@roles, value) do
      {:ok, role} ->
        role

      :error ->
        raise ArgumentError, "EHOS_ROLE must be one of: #{accepted()}; got #{inspect(value)}"
    end
  end

  defp accepted, do: @roles |> Map.keys() |> Enum.sort() |> Enum.join(", ")
end
