defmodule Ehos.Cluster.ConnectTimeout do
  @moduledoc """
  A connection's authentication with a connect timeout added to its TLS options, which `k8s`
  hands to Mint for every connection it opens, discovery's included.

  `k8s` opens each new connection inside one process for the node, and connects there before its
  caller's request goes out: an API server that accepts and never answers held that process, and
  every call through a new connection, for Mint's default of 30 seconds. With `timeout/0`, a call
  that finds the API server silent answers `:timeout` before its caller's 5 to 10 seconds are up:
  `Ehos.Cluster.ClientImpl` gives Mint's timeout the reason of its own. To an API server that speaks HTTP/2, as Kubernetes' does, `k8s` connects twice
  for a new connection, which stays within that time too.

  The process connects for one call at a time, so calls made together wait for each other's
  connects: the second and later may still answer `:timeout`. Only a change to `k8s` would end
  that.

  `k8s` takes no transport option of its own, and the options given to a request replace its TLS
  options whole, so the timeout goes where `k8s` builds them: the authentication's
  `K8s.Conn.RequestOptions`.
  """

  @enforce_keys [:auth]
  defstruct [:auth]

  @type t :: %__MODULE__{auth: struct() | nil}

  @doc "How long opening a connection to the API server may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 2_000
end
