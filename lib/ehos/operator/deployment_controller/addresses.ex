defmodule Ehos.Operator.DeploymentController.Addresses do
  @moduledoc """
  A deployment's addresses in `ehos-addresses` (D-117): each public entry's `Service` and
  `Ingress`, each mapped domain's `Ingress` (D-155), their certificates, the move of an address an
  earlier version made in the environment's namespace (#828), and the domains
  `Ehos.Operator.DeploymentController` reports in the status.
  """

  import Ehos.Operator.DeploymentController.Objects,
    only: [applied: 3, deleted: 6, listed: 6, each: 2, object_names: 1, ours?: 2, describe: 1]

  alias Bonny.Axn
  alias Ehos.Operator.DeploymentController.Objects
  alias Ehos.Operator.{Environment, Kube, Workload}

  @doc """
  Applies an address, `{host_label, service, ingress}`; its `Ingress` only when its entry is not
  in `withdrawn`.

  The Service first, so the route never names one that is not there. An address whose canonical
  route is withdrawn keeps its Service, which its mapped domain's route names (D-155).
  """
  @spec address_applied(K8s.Conn.t(), {String.t(), map(), map()}, [String.t()]) ::
          Objects.result()
  def address_applied(conn, {host_label, service, ingress}, withdrawn) do
    with :ok <- applied(conn, service, "AddressNotApplied") do
      if host_label in withdrawn, do: :ok, else: applied(conn, ingress, "AddressNotApplied")
    end
  end

  @doc """
  Removes the canonical `Ingress` of `host_label`'s entry, when `routed` names it.

  D-155: the canonical route of an entry whose mapping is active, when this pass found it; its
  certificate and Secret go with it, by their owner references.
  """
  @spec canonical_withdrawn(K8s.Conn.t(), [{String.t(), map(), map()}], [String.t()], String.t()) ::
          Objects.result()
  def canonical_withdrawn(conn, addresses, routed, host_label) do
    {_host_label, _service, %{"metadata" => %{"name" => name}}} =
      List.keyfind(addresses, host_label, 0)

    # Deleted once: a pass that found it gone writes nothing.
    if name in routed, do: canonical_deleted(conn, name), else: :ok
  end

  defp canonical_deleted(conn, name) do
    deleted(
      conn,
      "networking.k8s.io/v1",
      "Ingress",
      Workload.addresses_namespace(),
      name,
      "AddressNotWithdrawn"
    )
  end

  @doc """
  Lists this deployment's mapped domains' `Ingress`es.

  D-155 (#1250): this deployment's mapped domains' Ingresses, whichever environment of its name
  made them.
  """
  @spec mapped_found(K8s.Conn.t(), Workload.t()) :: {:ok, [map()]} | Objects.error()
  def mapped_found(conn, workload) do
    listed(
      conn,
      "networking.k8s.io/v1",
      "Ingress",
      Workload.addresses_namespace(),
      Map.put(Workload.labels(workload), Workload.mapped_label(), "true"),
      "DomainNotApplied"
    )
  end

  @doc """
  Whether the domain of a mapping, `{mapping, ingress}`, is free for `workload`; `found` are its
  own mapped domains' `Ingress`es.

  A domain whose Ingress another application or environment holds is refused, never taken over:
  the domain names the Ingress, so there is one to read, unless this deployment's own listing
  holds it.
  """
  @spec domain_free(K8s.Conn.t(), Workload.t(), [map()], {Workload.mapping(), map()}) ::
          Objects.result()
  def domain_free(conn, workload, found, {mapping, _ingress}) do
    if Enum.any?(found, &(&1["metadata"]["name"] == mapping.name)),
      do: :ok,
      else: domain_read(conn, workload, mapping)
  end

  # Not among this deployment's own: another's, or none.
  defp domain_read(conn, workload, mapping) do
    case Kube.current().get(
           conn,
           "networking.k8s.io/v1",
           "Ingress",
           Workload.addresses_namespace(),
           mapping.name
         ) do
      {:ok, ingress} ->
        if this_deployment?(ingress, workload),
          do: :ok,
          else:
            {:error, "DomainTaken",
             "#{mapping.name} is mapped to another application or environment, so " <>
               "#{workload.application} in #{workload.environment} cannot have it."}

      {:error, :not_found} ->
        :ok

      {:error, error} ->
        {:error, "DomainNotApplied", "Ingress #{mapping.name}: #{describe(error)}"}
    end
  end

  @doc """
  Removes, of `found`, each mapped domain's `Ingress` that `mapped` does not keep.

  A mapped domain's Ingress of this deployment that its spec no longer names, or whose labels
  differ from those it would be written with, which an address keeps: one an environment of the
  same name made before this one left, or one mapped to another entry before. Only the labels the
  operator writes count: one a webhook or a person adds would otherwise have it made again, and
  its certificate asked for again, on every pass. Its certificate and Secret go with it, by their
  owner references, and the spec's is made again.
  """
  @spec stale_mapped(K8s.Conn.t(), [map()], [{Workload.mapping(), map()}]) :: Objects.result()
  def stale_mapped(conn, found, mapped) do
    wanted =
      Map.new(mapped, fn {mapping, ingress} -> {mapping.name, ingress["metadata"]["labels"]} end)

    found
    |> Enum.reject(fn %{"metadata" => metadata} -> kept?(wanted, metadata) end)
    |> each(
      &deleted(
        conn,
        "networking.k8s.io/v1",
        "Ingress",
        Workload.addresses_namespace(),
        &1["metadata"]["name"],
        "DomainNotRemoved"
      )
    )
  end

  defp kept?(wanted, %{"name" => name} = metadata) do
    case Map.fetch(wanted, name) do
      {:ok, labels} -> Map.take(metadata["labels"] || %{}, Map.keys(labels)) == labels
      :error -> false
    end
  end

  defp this_deployment?(object, workload) do
    labels = get_in(object, ["metadata", "labels"]) || %{}

    ours?(object, workload) and
      labels[Environment.environment_label()] == workload.environment
  end

  @doc """
  Reports each mapped domain of `workload` in the status, as `domains`.

  D-155 (#1250): what the governance plane reads to move each mapping on: its certificate, as
  cert-manager reports it, and whether the entry's canonical address serves, is being certified,
  or is withdrawn. A certificate that cannot be read is reported unknown, and the pass goes on.
  """
  @spec domains_reported(Axn.t(), Workload.t(), Environment.t(), String.t()) :: Axn.t()
  def domains_reported(%Axn{} = axn, %Workload{domains: []}, _settings, _namespace_uid),
    do: Axn.update_status(axn, &Map.delete(&1, "domains"))

  def domains_reported(%Axn{resource: resource, conn: conn} = axn, workload, settings, uid) do
    withdrawn = Workload.withdrawn_entries(workload, resource)
    addresses = Workload.addresses(workload, settings, uid)

    reported =
      for mapping <- workload.domains do
        %{
          "entry" => mapping.entry,
          "name" => mapping.name,
          "certificate" => certificate_state(conn, Workload.tls_secret_name(mapping.name)),
          "canonical" => canonical_state(conn, workload, addresses, mapping, withdrawn)
        }
      end

    Axn.update_status(axn, &Map.put(&1, "domains", reported))
  end

  defp canonical_state(conn, workload, addresses, mapping, withdrawn) do
    host_label = Workload.name(workload.application, %{name: mapping.entry})

    cond do
      mapping.entry in withdrawn ->
        "Withdrawn"

      certified(conn, elem(List.keyfind(addresses, host_label, 0), 2)) == :ok ->
        "Served"

      true ->
        "Issuing"
    end
  end

  # The certificate's Ready condition, its expiry, and the issuances that failed, which cert-manager
  # counts until one succeeds.
  defp certificate_state(conn, name) do
    case Kube.current().get(
           conn,
           "cert-manager.io/v1",
           "Certificate",
           Workload.addresses_namespace(),
           name
         ) do
      {:ok, certificate} ->
        certificate_reported(certificate)

      {:error, :not_found} ->
        %{
          "ready" => "Unknown",
          "reason" => "NotMade",
          "message" => "cert-manager has not made the certificate yet."
        }

      {:error, error} ->
        %{
          "ready" => "Unknown",
          "reason" => "NotRead",
          "message" => bounded(describe(error), 32_768)
        }
    end
  end

  defp certificate_reported(certificate) do
    status = certificate["status"] || %{}
    ready = Enum.find(status["conditions"] || [], &(&1["type"] == "Ready")) || %{}

    %{"ready" => ready["status"] || "Unknown"}
    |> maybe_put("reason", bounded(ready["reason"], 256))
    |> maybe_put("message", bounded(ready["message"], 32_768))
    |> maybe_put("notAfter", status["notAfter"])
    |> maybe_put("failedIssuanceAttempts", status["failedIssuanceAttempts"])
    |> maybe_put("lastFailureTime", status["lastFailureTime"])
  end

  # As the status's schema bounds a text, in code points, as the API server counts them: one past
  # it, and the API server refuses the whole status, conditions included.
  defp bounded(text, most) when is_binary(text),
    do: text |> String.codepoints() |> Enum.take(most) |> Enum.join()

  defp bounded(_text, _most), do: nil

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  @doc """
  Removes, of `found_ingresses`, each address an earlier version made in the environment's
  namespace, once its successor has its certificate.

  D-117 (#828): the address an earlier version made for an entry in the environment's namespace,
  and its certificate, go once the entry's address in ehos-addresses has its own certificate, so
  the entry is served throughout. Until then both are, and the deployment says why it waits: on
  an installation whose CA does not yet issue in ehos-addresses, for as long as that lasts.
  """
  @spec moved(K8s.Conn.t(), Workload.t(), [map()], [{String.t(), map(), map()}]) ::
          Objects.result()
  def moved(conn, workload, found_ingresses, addresses) do
    namespace = Workload.namespace(workload)

    found_ingresses
    |> Enum.filter(&ours?(&1, workload))
    |> each(fn %{"metadata" => %{"name" => name}} ->
      case List.keyfind(addresses, name, 0) do
        nil -> :ok
        {_host_label, _service, ingress} -> earlier_removed(conn, namespace, name, ingress)
      end
    end)
  end

  defp earlier_removed(conn, namespace, name, ingress) do
    with :ok <- certified(conn, ingress),
         :ok <- certificate_removed(conn, "Ingress", namespace, name, "AddressNotMoved"),
         do: deleted(conn, "networking.k8s.io/v1", "Ingress", namespace, name, "AddressNotMoved")
  end

  # An address with no certificate cert-manager issues, because the installation asks for none or
  # names no issuer of cert-manager's, has nothing to wait for.
  defp certified(conn, %{"metadata" => metadata, "spec" => spec}) do
    issuer? =
      Map.keys(metadata["annotations"] || %{})
      |> Enum.any?(&(&1 in ["cert-manager.io/cluster-issuer", "cert-manager.io/issuer"]))

    case spec do
      %{"tls" => [%{"secretName" => secret} | _]} when issuer? ->
        case Kube.current().get(
               conn,
               "cert-manager.io/v1",
               "Certificate",
               Workload.addresses_namespace(),
               secret
             ) do
          {:ok, certificate} ->
            ready(certificate, spec)

          {:error, :not_found} ->
            {:error, "AddressNotMoved",
             not_moved(spec, "cert-manager has not made its certificate yet")}

          {:error, reason} ->
            {:error, "AddressNotMoved", not_moved(spec, describe(reason))}
        end

      _uncertified ->
        :ok
    end
  end

  defp ready(certificate, spec) do
    conditions = get_in(certificate, ["status", "conditions"]) || []

    case Enum.find(conditions, &(&1["type"] == "Ready")) do
      %{"status" => "True"} ->
        :ok

      %{"message" => message} when is_binary(message) ->
        {:error, "AddressNotMoved", not_moved(spec, "its certificate is not issued: " <> message)}

      _none ->
        {:error, "AddressNotMoved", not_moved(spec, "its certificate is not issued yet")}
    end
  end

  defp not_moved(%{"rules" => [%{"host" => host} | _]}, why),
    do:
      "#{host} is served from its environment's namespace until its address in " <>
        "#{Workload.addresses_namespace()} is: #{why}."

  @doc """
  Answers the addresses found and the names of their `Ingress`es.

  D-117: every application's addresses in the environment, from ehos-addresses, one entry per
  address: its Service, and whether its Ingress is there too, by which a stale one goes whole.
  """
  @spec addressed(K8s.Conn.t(), Workload.t()) :: {:ok, [map()], [String.t()]} | Objects.error()
  def addressed(conn, workload) do
    labels = Workload.environment_labels(workload)
    namespace = Workload.addresses_namespace()

    with {:ok, services} <- listed(conn, "v1", "Service", namespace, labels, "AddressNotApplied"),
         {:ok, ingresses} <-
           listed(conn, "networking.k8s.io/v1", "Ingress", namespace, labels, "AddressNotApplied") do
      # A mapped domain's Ingress is not an address: stale_mapped/3 keeps those (D-155).
      canonical = Enum.reject(ingresses, &mapped?/1)
      by_name = Map.new(services ++ canonical, &{&1["metadata"]["name"], &1})
      {:ok, Map.values(by_name), object_names(canonical)}
    end
  end

  defp mapped?(object),
    do: get_in(object, ["metadata", "labels", Workload.mapped_label()]) == "true"

  @doc """
  Removes, of `found`, this application's addresses not in `keep`.

  This application's addresses its spec no longer names, or that an environment of the same name
  made before this one left: the Ingress first, which takes its certificate with it (cert-manager
  owns the certificate's Secret, the Ingress the certificate), then the Service.
  """
  @spec stale_addresses(K8s.Conn.t(), Workload.t(), [map()], [String.t()]) :: Objects.result()
  def stale_addresses(conn, workload, found, keep) do
    found
    |> Enum.filter(&ours?(&1, workload))
    |> Enum.map(& &1["metadata"]["name"])
    |> Enum.reject(&(&1 in keep))
    |> each(&address_removed(conn, &1, "AddressNotApplied"))
  end

  @doc "Removes the address `name` in `ehos-addresses`, its `Ingress` first."
  @spec address_removed(K8s.Conn.t(), String.t(), String.t()) :: Objects.result()
  def address_removed(conn, name, reason) do
    namespace = Workload.addresses_namespace()

    with :ok <- deleted(conn, "networking.k8s.io/v1", "Ingress", namespace, name, reason),
         do: deleted(conn, "v1", "Service", namespace, name, reason)
  end

  @doc """
  Removes the certificate's Secret of an `Ingress` named `name`; for another kind, nothing.
  """
  @spec certificate_removed(K8s.Conn.t(), String.t(), String.t(), String.t(), String.t()) ::
          Objects.result()
  def certificate_removed(conn, "Ingress", namespace, name, reason),
    do: deleted(conn, "v1", "Secret", namespace, Workload.tls_secret_name(name), reason)

  def certificate_removed(_conn, _kind, _namespace, _name, _reason), do: :ok

  @doc """
  Removes the addresses that carry `labels`.

  D-117: the application's addresses in the environment, whichever environment of that name made
  them, found by its labels in ehos-addresses.
  """
  @spec addresses_removed(K8s.Conn.t(), map()) :: Objects.result()
  def addresses_removed(conn, labels) do
    namespace = Workload.addresses_namespace()

    with {:ok, services} <- listed(conn, "v1", "Service", namespace, labels, "NotRemoved"),
         {:ok, ingresses} <-
           listed(conn, "networking.k8s.io/v1", "Ingress", namespace, labels, "NotRemoved") do
      (services ++ ingresses)
      |> Enum.map(& &1["metadata"]["name"])
      |> Enum.uniq()
      |> each(&address_removed(conn, &1, "NotRemoved"))
    end
  end
end
