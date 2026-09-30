defmodule Ehos.Operator.DeploymentController do
  @moduledoc """
  Realises the data binding of `EhosDeployment` objects (D-54, D-55). Step 6 of Stage 5 adds the
  workload.

  For a deployment whose `spec.data` names a resource and a schema, it makes what
  `Ehos.Operator.Binding` lists, in this order:

    1. each role's password, written once as a Secret in `ehos-data`, which it never reads, and
       its copy in the environment's namespace, which it reads to know the password again;
    2. the two `DatabaseRole`s;
    3. the schema, as an entry of the resource's `apps` `Database`, which it adds to and never
       removes from;
    4. the rule that lets the application's pods reach the instance;
    5. once CloudNativePG reports the roles and the schema applied, the grants Job.

  It reports the condition `DataReady`: `True` once the grants Job has succeeded, or for a
  deployment that needs no database; `False` with the step it stopped at otherwise. Periodic
  reconciliation, every 30 seconds, tries again.

  A deployment carries the operator's finalizer. When it is deleted, the operator removes what it
  made in the environment's namespace, the network rule, the grants Job and the passwords' copies,
  and keeps what holds data in `ehos-data`: the roles, their passwords and the schema are kept, as
  their objects' reclaim policies say (D-54). Deploying the application there again writes new
  passwords, which CloudNativePG reloads.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, Condition, Environment, Kube}

  @finalizer "ehos.empowered.house/deployment"
  @data Binding.data_namespace()

  step(:finalize)
  step(Bonny.Pluggable.SkipObservedGenerations)
  step(:handle_event)

  @doc "The finalizer every `EhosDeployment` carries while the operator holds what it made."
  @spec finalizer() :: String.t()
  def finalizer, do: @finalizer

  @doc false
  @spec finalize(Axn.t(), keyword()) :: Axn.t()
  def finalize(%Axn{action: action, resource: %{"metadata" => metadata}} = axn, _opts)
      when action in [:add, :modify, :reconcile] and is_map_key(metadata, "deletionTimestamp") do
    if @finalizer in List.wrap(metadata["finalizers"]) do
      axn |> remove() |> Pluggable.Token.halt()
    else
      Pluggable.Token.halt(axn)
    end
  end

  def finalize(axn, _opts), do: axn

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    result =
      with {:ok, axn} <- hold(axn),
           {:ok, binding} <- data_binding(axn.resource),
           {:ok, settings} <- settings(),
           :ok <- provision(axn.conn, binding, settings) do
        {:ok, axn, "Provisioned", "The schema, its two roles and their grants are in place."}
      else
        :none ->
          {:ok, axn, "NoDatabase", "The deployment needs no database."}

        {:error, reason, message} ->
          {:error, axn, reason, message}
      end

    case result do
      {:ok, axn, reason, message} ->
        axn |> ready("True", reason, message) |> announce(action)

      {:error, axn, reason, message} ->
        Logger.info("Deployment #{axn.resource["metadata"]["name"]}: #{reason}: #{message}")

        axn
        |> ready("False", reason, message)
        |> announce(action, reason: reason, message: message)
    end
  end

  def handle_event(%Axn{action: :delete} = axn, _opts), do: axn

  defp hold(%Axn{resource: resource} = axn) do
    finalizers = List.wrap(resource["metadata"]["finalizers"])

    if @finalizer in finalizers do
      {:ok, axn}
    else
      case Kube.impl().put_finalizers(axn.conn, resource, [@finalizer | finalizers]) do
        :ok -> {:ok, put_in(axn.resource["metadata"]["finalizers"], [@finalizer | finalizers])}
        {:error, reason} -> {:error, "FinalizerNotAdded", describe(reason)}
      end
    end
  end

  # `hold/1` has run first, so a deployment with no database still carries the finalizer.
  defp data_binding(resource) do
    case Binding.from_deployment(resource) do
      {:ok, binding} -> {:ok, binding}
      :none -> :none
      {:error, message} -> {:error, "InvalidBinding", message}
    end
  end

  defp settings do
    case Keyword.fetch(Application.get_env(:ehos, Ehos.Operator, []), :environment) do
      {:ok, %Environment{} = settings} -> {:ok, settings}
      _none -> {:error, "NotConfigured", "The operator has no settings for bindings."}
    end
  end

  defp provision(conn, binding, settings) do
    with :ok <- environment(conn, binding),
         :ok <- passwords(conn, binding),
         :ok <- roles(conn, binding, settings),
         :ok <- schema(conn, binding),
         :ok <- applied(conn, Binding.network_policy(binding), "NetworkPolicyNotApplied"),
         :ok <- created_by_cloudnativepg(conn, binding) do
      grants(conn, binding, settings)
    end
  end

  # The environment's namespace is the operator's, and not being deleted.
  defp environment(conn, binding) do
    namespace = Binding.namespace(binding)

    case Kube.impl().get(conn, "v1", "Namespace", nil, namespace) do
      {:ok, existing} ->
        cond do
          not Environment.ours?(existing, binding.environment) ->
            {:error, "EnvironmentNotReady",
             "The namespace #{namespace} is not the environment's."}

          is_map_key(existing["metadata"], "deletionTimestamp") ->
            {:error, "EnvironmentNotReady", "The namespace #{namespace} is being deleted."}

          true ->
            :ok
        end

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's namespace #{namespace} is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", describe(reason)}
    end
  end

  # D-55: a password is written once into ehos-data, which the operator may not read, and its copy
  # into the environment, which it may. The copy is the one it knows the password by: without it,
  # a new password replaces both.
  defp passwords(conn, binding) do
    Enum.reduce_while([:owner, :app], :ok, fn role, :ok ->
      case password(conn, binding, role) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp password(conn, binding, role) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} ->
        with {:ok, password} <- known(copy), do: written(conn, binding, role, password)

      {:error, :not_found} ->
        replaced(conn, binding, role, Binding.new_password())

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp known(%{"data" => %{"password" => encoded}}) do
    case Base.decode64(encoded) do
      {:ok, password} -> {:ok, password}
      :error -> {:error, "PasswordNotWritten", "A password's copy is not base64."}
    end
  end

  defp known(_copy), do: {:error, "PasswordNotWritten", "A password's copy holds no password."}

  # The copy is there: the Secret in ehos-data is too, unless someone deleted it, and a create that
  # finds the name taken says so without reading it.
  defp written(conn, binding, role, password) do
    case Kube.impl().create(conn, Binding.password(binding, role, password, @data)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  defp replaced(conn, binding, role, password) do
    name = Binding.secret_name(binding, role)

    with :ok <- deleted(conn, "v1", "Secret", @data, name, "PasswordNotWritten"),
         :ok <- created(conn, Binding.password(binding, role, password, @data)),
         :ok <-
           created(conn, Binding.password(binding, role, password, Binding.namespace(binding))) do
      :ok
    end
  end

  defp created(conn, manifest) do
    case Kube.impl().create(conn, manifest) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{manifest["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  defp roles(conn, binding, settings) do
    Enum.reduce_while([:owner, :app], :ok, fn role, :ok ->
      case applied(conn, Binding.database_role(binding, role, settings), "RoleNotApplied") do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  # D-54: the schema is added to the resource's apps Database, whose other entries are other
  # bindings': it is read, and written back with its version, so no entry is lost to a race.
  defp schema(conn, binding) do
    name = Binding.database_name(binding.resource)
    entry = Binding.schema_entry(binding)
    owner = entry["owner"]

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:error, :not_found} ->
        case Kube.impl().create(conn, Binding.database(binding.resource, [entry])) do
          :ok -> :ok
          {:error, reason} -> {:error, "SchemaNotAdded", describe(reason)}
        end

      {:ok, database} ->
        schemas = get_in(database, ["spec", "schemas"]) || []

        case Enum.find(schemas, &(&1["name"] == binding.schema)) do
          nil ->
            case Kube.impl().merge(conn, database, %{"spec" => %{"schemas" => schemas ++ [entry]}}) do
              :ok -> :ok
              {:error, reason} -> {:error, "SchemaNotAdded", describe(reason)}
            end

          %{"owner" => ^owner} ->
            :ok

          _another_owner ->
            {:error, "SchemaTaken", "The schema #{binding.schema} is owned by another role."}
        end

      {:error, reason} ->
        {:error, "SchemaNotAdded", describe(reason)}
    end
  end

  # The grants need both roles and the schema to exist: CloudNativePG reports each applied.
  defp created_by_cloudnativepg(conn, binding) do
    roles_applied? =
      Enum.all?([:owner, :app], fn role ->
        name = String.replace(Binding.role_name(binding, role), "_", "-")

        match?(
          {:ok, %{"status" => %{"applied" => true}}},
          Kube.impl().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name)
        )
      end)

    schema_applied? =
      case Kube.impl().get(
             conn,
             "postgresql.cnpg.io/v1",
             "Database",
             @data,
             Binding.database_name(binding.resource)
           ) do
        {:ok, %{"status" => %{"schemas" => schemas}}} when is_list(schemas) ->
          Enum.any?(schemas, &(&1["name"] == binding.schema and &1["applied"] == true))

        _not_yet ->
          false
      end

    if roles_applied? and schema_applied?,
      do: :ok,
      else:
        {:error, "Provisioning", "CloudNativePG has not applied the roles and the schema yet."}
  end

  defp grants(conn, binding, settings) do
    namespace = Binding.namespace(binding)
    job = Binding.grants_job(binding, settings)
    name = job["metadata"]["name"]

    case Kube.impl().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} ->
        case Kube.impl().create(conn, job) do
          result when result in [:ok, {:error, :already_exists}] ->
            {:error, "Granting", "The grants Job #{name} is starting."}

          {:error, reason} ->
            {:error, "GrantsNotStarted", describe(reason)}
        end

      {:ok, %{"status" => status}} ->
        cond do
          (status["succeeded"] || 0) > 0 ->
            :ok

          failed?(status) ->
            {:error, "GrantsFailed", "The grants Job #{name} failed; see its logs."}

          true ->
            {:error, "Granting", "The grants Job #{name} is running."}
        end

      {:ok, _no_status} ->
        {:error, "Granting", "The grants Job #{name} is starting."}

      {:error, reason} ->
        {:error, "GrantsNotStarted", describe(reason)}
    end
  end

  defp failed?(status) do
    Enum.any?(status["conditions"] || [], &(&1["type"] == "Failed" and &1["status"] == "True"))
  end

  defp applied(conn, manifest, reason) do
    case Kube.impl().apply(conn, manifest) do
      :ok ->
        :ok

      {:error, error} ->
        {:error, reason,
         "#{manifest["kind"]} #{manifest["metadata"]["name"]}: #{describe(error)}"}
    end
  end

  defp deleted(conn, api_version, kind, namespace, name, reason) do
    case Kube.impl().delete(conn, api_version, kind, namespace, name) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, error} -> {:error, reason, "#{kind} #{name}: #{describe(error)}"}
    end
  end

  # What it made in the environment's namespace goes; what holds data in ehos-data stays (D-54).
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    result =
      case {Binding.from_deployment(resource), settings()} do
        {{:ok, binding}, {:ok, settings}} -> removed(conn, binding, settings)
        _nothing_made -> :ok
      end

    case result do
      :ok ->
        release(axn)

      {:error, _reason, message} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: #{message}")
        axn
    end
  end

  defp removed(conn, binding, settings) do
    namespace = Binding.namespace(binding)
    policy = Binding.network_policy(binding)["metadata"]["name"]

    with :ok <-
           deleted(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, policy, "NotRemoved"),
         :ok <-
           deleted(
             conn,
             "batch/v1",
             "Job",
             namespace,
             Binding.job_name(binding, settings),
             "NotRemoved"
           ),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :owner),
             "NotRemoved"
           ) do
      deleted(conn, "v1", "Secret", namespace, Binding.secret_name(binding, :app), "NotRemoved")
    end
  end

  defp release(%Axn{resource: resource} = axn) do
    finalizers = List.delete(List.wrap(resource["metadata"]["finalizers"]), @finalizer)

    case Kube.impl().put_finalizers(axn.conn, resource, finalizers) do
      result when result in [:ok, {:error, :not_found}] ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Cannot remove the finalizer of #{resource["metadata"]["name"]}: #{describe(reason)}"
        )

        axn
    end
  end

  defp ready(axn, status, reason, message) do
    condition = %{
      "type" => "DataReady",
      "status" => status,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    Axn.update_status(axn, fn status ->
      Map.put(
        status,
        "conditions",
        Condition.put(Map.get(status, "conditions", []), condition, now)
      )
    end)
  end

  defp announce(axn, action, failure \\ nil)
  defp announce(axn, :reconcile, _failure), do: axn

  defp announce(axn, _action, nil),
    do:
      Axn.success_event(axn, reason: "Provisioned", message: "The deployment's data is in place.")

  defp announce(axn, _action, failure), do: Axn.failure_event(axn, failure)

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
