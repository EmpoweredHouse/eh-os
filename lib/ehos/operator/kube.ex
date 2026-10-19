defmodule Ehos.Operator.Kube do
  @moduledoc """
  The calls the operator's controllers make to the Kubernetes API, beyond what bonny makes for
  them (the watch, status and events).

  A behaviour so the controllers can be tested without a cluster (`Ehos.Operator.KubeMock`); the
  implementation is `Ehos.Operator.Kube.Client`, chosen with `config :ehos, Ehos.Operator, kube:`.
  Every call answers within `timeout/0`, or fails with `:timeout`.
  """

  @typedoc "A reason the API server gave, or `:timeout` (`Ehos.Cluster.run/3`)."
  @type error :: Ehos.Cluster.error()

  @doc "Creates `manifest`. An object of that name already there is `{:error, :already_exists}`."
  @callback create(K8s.Conn.t(), manifest :: map()) :: :ok | {:error, error()}

  @doc "Applies `manifest` server-side, as the operator's field manager, taking over any conflict."
  @callback apply(K8s.Conn.t(), manifest :: map()) :: :ok | {:error, error()}

  @doc "Gets an object: `api_version`, `kind`, its namespace (nil when cluster-scoped), its name."
  @callback get(K8s.Conn.t(), String.t(), String.t(), String.t() | nil, String.t()) ::
              {:ok, map()} | {:error, error()}

  @doc """
  Lists the objects of a kind in a namespace that carry every one of `labels`, of which there is at
  least one: an empty map is `{:error, {:invalid, _}}`, never every object.
  """
  @callback list(K8s.Conn.t(), String.t(), String.t(), String.t(), labels :: map()) ::
              {:ok, [map()]} | {:error, error()}

  @doc "Deletes an object, named as for `get`, and what it owns with it."
  @callback delete(K8s.Conn.t(), String.t(), String.t(), String.t() | nil, String.t()) ::
              :ok | {:error, error()}

  @doc """
  Sets `object`'s finalizers to `finalizers` with a merge patch that carries the object's
  `resourceVersion`, so a change made since it was read is a `:conflict`, never overwritten.
  """
  @callback put_finalizers(K8s.Conn.t(), object :: map(), finalizers :: [String.t()]) ::
              :ok | {:error, error()}

  @doc """
  Merges `changes` into `object` with a merge patch that carries the object's `resourceVersion`, so
  a change made since it was read is a `:conflict`, never overwritten. A list in `changes` replaces
  the object's whole list.
  """
  @callback merge(K8s.Conn.t(), object :: map(), changes :: map()) :: :ok | {:error, error()}

  @doc """
  Applies `object`'s `status` to its status subresource, as bonny's pipeline does after a pass, for
  a pass that ends before that step: a removal, whose pipeline is halted (#652).
  """
  @callback apply_status(K8s.Conn.t(), object :: map()) :: :ok | {:error, error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 10_000

  @doc "The implementation configured for this node."
  @spec impl() :: module()
  def impl do
    :ehos
    |> Application.get_env(Ehos.Operator, [])
    |> Keyword.get(:kube, Ehos.Operator.Kube.Client)
  end
end
