defmodule Ehos.Cluster.ConnectTimeout do
  @moduledoc """
  A connection's authentication with a connect timeout added to its TLS options, which `k8s`
  hands to Mint for every connection it opens, discovery's included.

  `k8s` opens each connection inside one process for the node, and connects twice there: an API
  server that accepts and never answers would hold that process, and every call through a new
  connection, for Mint's default of 30 seconds each time. Two connects within `timeout/0` stay
  below `Ehos.Cluster.Client`'s callers, who wait 5 to 10 seconds. `k8s` takes no transport option
  of its own, and the options given to a request replace its TLS options whole, so the timeout
  goes where `k8s` builds them: the authentication's `K8s.Conn.RequestOptions`.
  """

  @enforce_keys [:auth]
  defstruct [:auth]

  @type t :: %__MODULE__{auth: struct() | nil}

  @doc "How long opening a connection to the API server may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 2_000

  defimpl K8s.Conn.RequestOptions do
    alias K8s.Conn.RequestOptions

    @spec generate(Ehos.Cluster.ConnectTimeout.t()) :: RequestOptions.generate_t()
    def generate(%{auth: auth}) do
      with {:ok, options} <- RequestOptions.generate(auth) do
        {:ok, %{options | ssl_options: options.ssl_options ++ [timeout: @for.timeout()]}}
      end
    end
  end
end
