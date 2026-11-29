defmodule Ehos.Operator.Kube do
  @moduledoc """
  Defines the calls the operator's controllers make to the Kubernetes API, beyond what bonny makes
  for them (the watch, status and events).

  A behaviour so the controllers can be tested without a cluster (`Ehos.Operator.KubeMock`); the
  implementation is `Ehos.Operator.KubeImpl`, chosen at compile time with
  `config :ehos, Ehos.Operator.Kube, impl: …` (D-160).
  Every call answers within `timeout/0`, or fails with `:timeout`.
  """

  @typedoc """
  A reason the API server gave, or `:timeout` (`c:Ehos.Cluster.Client.read/3`,
  `c:Ehos.Cluster.Client.run/3`).
  """
  @type error :: Ehos.Cluster.error()

  @doc "Creates `manifest`. An object of that name already there is `{:error, :already_exists}`."
  @callback create(K8s.Conn.t(), manifest :: map()) :: :ok | {:error, error()}

  @doc """
  Creates `manifest`, as `create/2` does, and answers the object the API server created, whose
  `resourceVersion` a later read is compared with: a session's role's Secret (D-171).
  """
  @callback create_returning(K8s.Conn.t(), manifest :: map()) :: {:ok, map()} | {:error, error()}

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

  @doc """
  Lists every object of a kind, in every namespace, for what the operator must see whole: the
  cluster's nodes, pods and service ranges, whose addresses a range outside must not cover (D-170).
  It reads the list in pages, so no one answer of the API server holds every object (#1649).
  """
  @callback list_every(K8s.Conn.t(), String.t(), String.t()) ::
              {:ok, [map()]} | {:error, error()}

  @doc """
  Lists every object of a kind in `namespace`, in pages as `list_every/3` does: for what the
  operator adds up across one kind of its own objects, which carry no label to select them by,
  such as the storage of every environment's account for events (D-206).
  """
  @callback list_namespace(K8s.Conn.t(), String.t(), String.t(), String.t()) ::
              {:ok, [map()]} | {:error, error()}

  @doc """
  The log of the pod `name` in `namespace`, at most `limit_bytes` of it: a check Job's, whose last
  line holds its result (D-170).
  """
  @callback log(K8s.Conn.t(), String.t(), String.t(), limit_bytes :: pos_integer()) ::
              {:ok, String.t()} | {:error, error()}

  @doc "Deletes an object, named as for `get`, and what it owns with it."
  @callback delete(K8s.Conn.t(), String.t(), String.t(), String.t() | nil, String.t()) ::
              :ok | {:error, error()}

  @doc """
  Deletes an object, named as for `get`, only while its uid is `uid`, with what it owns. Another
  object of that name, made since `uid`'s was read, is `{:error, :conflict}`, and left.
  """
  @callback delete_exact(
              K8s.Conn.t(),
              String.t(),
              String.t(),
              String.t() | nil,
              String.t(),
              uid :: String.t()
            ) :: :ok | {:error, error()}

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

  @doc """
  Applies `object`'s `status` to its status subresource as `field_manager`, which then owns only
  the fields `object` names: for a field written in the middle of a pass, which the pass's own
  status, written by `ehos-operator` at its end, must neither drop nor be dropped by.
  """
  @callback apply_status_as(K8s.Conn.t(), object :: map(), field_manager :: String.t()) ::
              :ok | {:error, error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 10_000

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Operator.KubeImpl do
  @moduledoc """
  Implements `Ehos.Operator.Kube` through the `k8s` library, as the operator's field manager,
  each call bounded by `Ehos.Operator.Kube.timeout/0` (`c:Ehos.Cluster.Client.read/3`,
  `c:Ehos.Cluster.Client.run/3`).
  """

  @behaviour Ehos.Operator.Kube

  alias Ehos.Cluster.Client
  alias Ehos.Operator.{DeleteOptionsBody, Kube}

  @field_manager "ehos-operator"
  # #1649: the objects a page of `list_every/3` holds at most, and the pages it reads at most: a
  # continue token that never ends would otherwise read for ever.
  @page "500"
  @pages 1_000

  @impl true
  def create(conn, manifest), do: manifest |> K8s.Client.create() |> run(conn)

  @impl true
  def create_returning(conn, manifest),
    do: Client.current().submit(conn, K8s.Client.create(manifest), Kube.timeout())

  @impl true
  def apply(conn, manifest),
    do: manifest |> K8s.Client.apply(field_manager: @field_manager, force: true) |> run(conn)

  @impl true
  def get(conn, api_version, kind, namespace, name) do
    api_version |> K8s.Client.get(kind, path(namespace, name)) |> read(conn)
  end

  @impl true
  # An empty selector would list every object of the kind in the namespace.
  def list(_conn, _api_version, _kind, _namespace, labels) when labels == %{},
    do: {:error, {:invalid, "a list names at least one label"}}

  def list(conn, api_version, kind, namespace, labels) do
    operation =
      api_version |> K8s.Client.list(kind, namespace: namespace) |> K8s.Selector.label(labels)

    operation |> read(conn) |> Ehos.Cluster.items()
  end

  # k8s's own pager (K8s.Client.stream/3) runs its requests itself, without the bound of each call
  # here (Ehos.Cluster.Client.read/3), and past the behaviour the tests replace.
  @impl true
  def list_every(conn, api_version, kind),
    do: pages(conn, {api_version, kind, :all}, nil, 1, [])

  @impl true
  def list_namespace(conn, api_version, kind, namespace) when is_binary(namespace),
    do: pages(conn, {api_version, kind, namespace}, nil, 1, [])

  defp pages(_conn, _kind, _continue, page, _read_so_far) when page > @pages,
    do: {:error, :too_many_pages}

  defp pages(conn, {api_version, kind, namespace} = of, continue, page, read_so_far) do
    operation =
      api_version
      |> K8s.Client.list(kind, namespace: namespace)
      |> K8s.Operation.put_query_param(:limit, @page)
      |> continued(continue)

    with {:ok, list} <- read(operation, conn),
         {:ok, items} <- Ehos.Cluster.items({:ok, list}),
         do: next_page(conn, of, list, page, [items | read_so_far])
  end

  defp next_page(conn, of, list, page, read_so_far) do
    case get_in(list, ["metadata", "continue"]) do
      next when is_binary(next) and next != "" ->
        pages(conn, of, next, page + 1, read_so_far)

      _last ->
        {:ok, read_so_far |> Enum.reverse() |> Enum.concat()}
    end
  end

  defp continued(operation, nil), do: operation
  defp continued(operation, next), do: K8s.Operation.put_query_param(operation, :continue, next)

  @impl true
  def log(conn, namespace, name, limit_bytes) do
    operation =
      "v1"
      |> K8s.Client.get("pods/log", namespace: namespace, name: name)
      |> K8s.Operation.put_query_param(:limitBytes, Integer.to_string(limit_bytes))

    case read(operation, conn) do
      {:ok, text} when is_binary(text) -> {:ok, text}
      {:ok, _other} -> {:error, :not_a_log}
      {:error, reason} -> {:error, reason}
    end
  end

  # Background propagation: a Job's pods go with it, where the API's default for Jobs leaves them.
  @impl true
  def delete(conn, api_version, kind, namespace, name) do
    api_version
    |> K8s.Client.delete(kind, path(namespace, name))
    |> K8s.Operation.put_query_param(:propagationPolicy, "Background")
    |> run(conn)
  end

  # The API server deletes the object only while the precondition's uid is its own. `k8s` builds a
  # DELETE with no body and sends none (`Ehos.Operator.DeleteOptionsBody`), so both are put back.
  @impl true
  def delete_exact(conn, api_version, kind, namespace, name, uid) do
    options = %{
      "apiVersion" => "v1",
      "kind" => "DeleteOptions",
      "propagationPolicy" => "Background",
      "preconditions" => %{"uid" => uid}
    }

    operation = K8s.Client.delete(api_version, kind, path(namespace, name))
    run(%{operation | data: options}, DeleteOptionsBody.into(conn))
  end

  @impl true
  def put_finalizers(conn, object, finalizers),
    do: merge(conn, object, %{"metadata" => %{"finalizers" => finalizers}})

  @impl true
  def merge(conn, object, changes) do
    patch =
      Map.merge(changes, %{
        "apiVersion" => object["apiVersion"],
        "kind" => object["kind"],
        "metadata" =>
          Map.merge(Map.get(changes, "metadata", %{}), %{
            "name" => object["metadata"]["name"],
            "namespace" => object["metadata"]["namespace"],
            "resourceVersion" => object["metadata"]["resourceVersion"]
          })
      })

    patch |> K8s.Client.patch(:merge) |> run(conn)
  end

  # As bonny's own status step applies it, under the same field manager, and bounded as every call
  # here is.
  @impl true
  def apply_status(conn, object), do: apply_status_as(conn, object, @field_manager)

  @impl true
  def apply_status_as(conn, object, field_manager) do
    object = object |> Bonny.Resource.drop_managed_fields() |> Bonny.Resource.drop_rv()

    object["apiVersion"]
    |> K8s.Client.apply(
      {object["kind"], "Status"},
      [namespace: object["metadata"]["namespace"], name: object["metadata"]["name"]],
      object,
      field_manager: field_manager,
      force: true
    )
    |> run(conn)
  end

  defp path(nil, name), do: [name: name]
  defp path(namespace, name), do: [namespace: namespace, name: name]

  defp read(operation, conn), do: Client.current().read(conn, operation, Kube.timeout())
  defp run(operation, conn), do: Client.current().run(conn, operation, Kube.timeout())
end
