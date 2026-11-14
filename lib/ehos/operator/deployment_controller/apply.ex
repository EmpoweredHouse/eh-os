defmodule Ehos.Operator.DeploymentController.Apply do
  @moduledoc """
  Applies the workload of a deployment in its order (D-55, D-56), which
  `Ehos.Operator.DeploymentController` reports as `Ready`: what the workload runs with, its
  addresses, the rule admitting the ingress controller, its egress proxy, and its `Deployment`.
  The names the spec no longer carries go first, and a name another application holds is refused.
  """

  import Ehos.Operator.DeploymentController.Objects,
    only: [
      applied: 3,
      deleted: 6,
      each: 2,
      object_names: 1,
      ours?: 2,
      application_of: 1,
      describe: 1,
      certificate_removed: 5
    ]

  alias Ehos.Operator.DeploymentController.{Addresses, Egress, Objects, Secrets}
  alias Ehos.Operator.{Environment, Kube, Rollout, Workload}

  @doc """
  Applies `workload`, made from `source`, and answers its client key's public half, or nil, and
  the move of the addresses an earlier version made, which the caller runs.

  D-55, D-56: what the workload runs with first, then its addresses, then the workload itself.
  Names the spec no longer carries go, so a removed entry takes its Service and route with it.
  D-117: the addresses are in ehos-addresses; one an earlier version made in the environment's
  namespace goes once its successor has its certificate: the move it returns, which the caller
  runs once the rollout is observed (`Ehos.Operator.DeploymentController.Addresses.moved/4`, #828).
  D-155 (#1250): each mapped domain's Ingress after its entry's address, and an entry's canonical
  Ingress withdrawn only after it, once the mapping is active; a mapping the spec no longer names
  goes with the stale addresses.
  """
  @spec workload(K8s.Conn.t(), map(), Workload.t(), Environment.t(), Rollout.source(), String.t()) ::
          {:ok, map() | nil, (-> Objects.result())} | Objects.error()
  def workload(conn, resource, workload, settings, source, namespace_uid) do
    services = Workload.services(workload)
    addresses = Workload.addresses(workload, settings, namespace_uid)
    mapped = Workload.mapped_ingresses(workload, settings, namespace_uid)

    withdrawn =
      for entry <- Workload.withdrawn_entries(workload, resource),
          do: Workload.name(workload.application, %{name: entry})

    address_names =
      for {_host_label, service, _ingress} <- addresses, do: service["metadata"]["name"]

    host_labels = for {host_label, _service, _ingress} <- addresses, do: host_label

    # Stale names go first, so another application waiting for one is not held up by the rest of
    # this pass failing.
    with {:ok, found_services} <- managed(conn, workload, "v1", "Service"),
         {:ok, found_ingresses} <- managed(conn, workload, "networking.k8s.io/v1", "Ingress"),
         {:ok, found_addresses, routed} <- Addresses.addressed(conn, workload),
         {:ok, found_mapped} <- Addresses.mapped_found(conn, workload),
         :ok <- each(mapped, &Addresses.domain_free(conn, workload, found_mapped, &1)),
         :ok <-
           stale(
             conn,
             workload,
             "networking.k8s.io/v1",
             "Ingress",
             found_ingresses,
             host_labels
           ),
         :ok <- stale(conn, workload, "v1", "Service", found_services, object_names(services)),
         :ok <- Addresses.stale_addresses(conn, workload, found_addresses, address_names),
         :ok <- Addresses.stale_mapped(conn, found_mapped, mapped),
         # An address's name is its host's, which its Service's is: the check covers both.
         :ok <- names_free(workload, "Service", found_services, object_names(services)),
         :ok <- Secrets.secret_key_base(conn, workload),
         :ok <- Secrets.secrets_written(conn, workload),
         {:ok, client_key} <- Secrets.sign_in_key(conn, workload),
         :ok <- each(services, &applied(conn, &1, "ServiceNotApplied")),
         :ok <- each(addresses, &Addresses.address_applied(conn, &1, withdrawn)),
         :ok <-
           each(mapped, fn {_mapping, ingress} -> applied(conn, ingress, "DomainNotApplied") end),
         :ok <- each(withdrawn, &Addresses.canonical_withdrawn(conn, addresses, routed, &1)),
         :ok <- network_rules(conn, workload, settings),
         :ok <- Egress.egress_proxy(conn, workload, settings),
         :ok <-
           applied(
             conn,
             workload
             |> Workload.deployment(settings)
             |> Secrets.client_key_kid(client_key)
             |> Rollout.mark(resource, source),
             "DeploymentNotApplied"
           ),
         :ok <- Secrets.secrets_pruned(conn, resource, workload),
         do:
           {:ok, client_key,
            fn -> Addresses.moved(conn, workload, found_ingresses, addresses) end}
  end

  # What the operator made of a kind in the environment, for every application there.
  defp managed(conn, workload, api_version, kind) do
    namespace = Workload.namespace(workload)
    labels = Workload.environment_labels(workload)

    case Kube.current().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} ->
        {:ok, objects}

      {:error, reason} ->
        {:error, "#{kind}NotApplied", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end

  # D-55: an entry's name is <application>-<entry>, so ledger's api and ledger-api's web are both
  # ledger-api. A name another application's object holds is refused, never taken over: applying
  # it would send that application's route to this one's pods. The operator's admission policy
  # refuses the write too, for two passes that both found the name free. A list's items carry no
  # kind, so it is the caller's.
  defp names_free(workload, kind, found, wanted) do
    case Enum.find(found, &(&1["metadata"]["name"] in wanted and not ours?(&1, workload))) do
      nil ->
        :ok

      %{"metadata" => %{"name" => name}} = object ->
        {:error, "NameTaken",
         "#{kind} #{name} is #{holder(object)} in #{workload.environment}, so " <>
           "#{workload.application} cannot have an entry of that name."}
    end
  end

  defp holder(object) do
    case application_of(object) do
      nil -> "held by an object with no application's label"
      application -> "#{application}'s"
    end
  end

  # This application's objects of a kind that its spec no longer names, and an Ingress's
  # certificate with it.
  defp stale(conn, workload, api_version, kind, found, keep) do
    namespace = Workload.namespace(workload)

    found
    |> Enum.filter(&ours?(&1, workload))
    |> Enum.map(& &1["metadata"]["name"])
    |> Enum.reject(&(&1 in keep))
    |> each(fn name ->
      # The certificate first: once its Ingress is gone, nothing names it to be removed again.
      with :ok <- certificate_removed(conn, kind, namespace, name, "#{kind}NotApplied") do
        deleted(conn, api_version, kind, namespace, name, "#{kind}NotApplied")
      end
    end)
  end

  defp network_rules(conn, workload, settings) do
    with :ok <- ingress_rule(conn, workload, settings), do: callers_rule(conn, workload)
  end

  # Without a public entry there is no rule, and one an earlier spec had goes; the binding's rule,
  # the rule to the workload's egress proxy and a utility service's callers rule, which carry the
  # same labels, stay.
  defp ingress_rule(conn, workload, settings) do
    case Workload.network_policy(workload, settings) do
      nil ->
        # `pruned/5` keeps what this returns true for: every rule but the ingress rule.
        pruned(conn, workload, "networking.k8s.io/v1", "NetworkPolicy", fn name ->
          name != Workload.network_policy_name(workload)
        end)

      policy ->
        applied(conn, policy, "NetworkPolicyNotApplied")
    end
  end

  # D-175: a utility service with no caller has no rule admitting callers, and one an earlier spec
  # had goes, by its name; an application never has one.
  defp callers_rule(conn, %Workload{kind: :service} = workload) do
    case Workload.callers_policy(workload) do
      nil ->
        deleted(
          conn,
          "networking.k8s.io/v1",
          "NetworkPolicy",
          Workload.namespace(workload),
          Workload.callers_policy_name(workload),
          "NetworkPolicyNotApplied"
        )

      policy ->
        applied(conn, policy, "NetworkPolicyNotApplied")
    end
  end

  defp callers_rule(_conn, _application), do: :ok

  # Reads what carries the workload's labels, and removes what `keep?` does not keep: a list, not a
  # write, on a pass that finds nothing to remove.
  defp pruned(conn, workload, api_version, kind, keep?) do
    namespace = Workload.namespace(workload)

    case Kube.current().list(conn, api_version, kind, namespace, Workload.labels(workload)) do
      {:ok, objects} ->
        objects
        |> Enum.map(& &1["metadata"]["name"])
        |> Enum.reject(keep?)
        |> each(&deleted(conn, api_version, kind, namespace, &1, "#{kind}NotApplied"))

      {:error, reason} ->
        {:error, "#{kind}NotApplied", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end
end
