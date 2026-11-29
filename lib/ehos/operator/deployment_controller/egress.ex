defmodule Ehos.Operator.DeploymentController.Egress do
  @moduledoc """
  Applies and removes a deployment's egress proxy in `ehos-egress` (D-135): the proxy for the
  hosts its spec names, the rule admitting its pods to it, and the installation's pull
  credential's copy there.
  """

  import Ehos.Operator.DeploymentController.Objects,
    only: [applied: 3, deleted: 6, listed: 6, each: 2, describe: 1]

  alias Ehos.Operator.DeploymentController.Objects
  alias Ehos.Operator.{EgressProxy, Environment, Kube, Workload}

  @doc """
  Applies `workload`'s egress proxy, or removes it when the workload reaches no host.

  D-135 (#918): the workload's egress proxy in ehos-egress, for the hosts the source spec names,
  and the rule admitting its pods to it, before the workload starts with the proxy's address; with
  no host, the proxy and the rule go. A write the admission policy refuses, as during an upgrade
  before the policy and the operator agree on the image, fails this pass, and the next one tries
  again.
  """
  @spec egress_proxy(K8s.Conn.t(), Workload.t(), Environment.t()) :: Objects.result()
  def egress_proxy(conn, %Workload{egress: []} = workload, _settings) do
    namespace = Workload.namespace(workload)
    name = Workload.egress_policy_name(workload)

    # Read first, so a pass that finds nothing to remove writes nothing.
    with :ok <- egress_removed(conn, Workload.labels(workload), "EgressProxyNotApplied") do
      rule_removed(conn, namespace, name)
    end
  end

  def egress_proxy(conn, workload, settings) do
    with :ok <-
           pull_credential(conn, settings, Workload.egress_namespace(), "EgressProxyNotApplied"),
         :ok <-
           each(
             EgressProxy.objects(workload, settings),
             &applied(conn, &1, "EgressProxyNotApplied")
           ) do
      applied(conn, Workload.egress_policy(workload), "EgressProxyNotApplied")
    end
  end

  defp rule_removed(conn, namespace, name) do
    case Kube.current().get(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, name) do
      {:error, :not_found} ->
        :ok

      {:ok, _rule} ->
        deleted(
          conn,
          "networking.k8s.io/v1",
          "NetworkPolicy",
          namespace,
          name,
          "EgressProxyNotApplied"
        )

      {:error, error} ->
        {:error, "EgressProxyNotApplied", "NetworkPolicy #{name}: #{describe(error)}"}
    end
  end

  @doc """
  The installation's pull credential, copied into `namespace`, `ehos-egress` or `ehos-bus`, as into
  every environment, for the proxies' pods; only the operator writes there (D-55, D-135, D-206).
  Without one, a copy an earlier credential left goes, as an environment's does. A failure is
  `reason`.
  """
  @spec pull_credential(K8s.Conn.t(), Environment.t(), String.t(), String.t()) :: Objects.result()
  def pull_credential(conn, %Environment{pull_credential: nil}, namespace, reason) do
    name = Environment.pull_secret_name()

    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:error, :not_found} -> :ok
      {:ok, _copy} -> deleted(conn, "v1", "Secret", namespace, name, reason)
      {:error, error} -> {:error, reason, "Secret #{name}: #{describe(error)}"}
    end
  end

  # The path is EHOS_PULL_CREDENTIAL_FILE, which the chart sets to the file it mounts, never input
  # from a request or an object.
  # sobelow_skip ["Traversal.FileModule"]
  def pull_credential(conn, %Environment{pull_credential: path}, namespace, reason) do
    with {:ok, document} <- File.read(path),
         {:ok, %{"auths" => auths}} when is_map(auths) <- Jason.decode(document) do
      applied(conn, EgressProxy.pull_secret(document, namespace), reason)
    else
      {:error, why} when is_atom(why) ->
        {:error, reason,
         "The pull credential at #{path} cannot be read: #{:file.format_error(why)}"}

      _not_a_credential ->
        {:error, reason, "The pull credential at #{path} is not a .dockerconfigjson document."}
    end
  end

  @doc """
  Removes the egress proxy that carries `labels`; a failure is `reason`.

  The application's egress proxy in its environment, found by its labels in ehos-egress: the
  proxy first, so no pod runs on without its rule, then its rule, address and configuration.
  """
  @spec egress_removed(K8s.Conn.t(), map(), String.t()) :: Objects.result()
  def egress_removed(conn, labels, reason) do
    namespace = Workload.egress_namespace()

    each(EgressProxy.kinds(), fn {api_version, kind} ->
      with {:ok, objects} <- listed(conn, api_version, kind, namespace, labels, reason) do
        each(
          objects,
          &deleted(conn, api_version, kind, namespace, &1["metadata"]["name"], reason)
        )
      end
    end)
  end
end
