defmodule Ehos.Operator.DeploymentController do
  @moduledoc """
  Realises `EhosDeployment` objects (D-54, D-55, D-56): the data binding first, then the workload.

  For a deployment whose `spec.data` names a resource and a schema, it first checks that the
  schema's roles, if they exist, are this application's in this environment (`RoleTaken`
  otherwise), and that a schema without them is not one kept from an earlier binding
  (`SchemaLeft`), then makes what `Ehos.Operator.Binding` lists, in this order:

    1. each role's password: its copy in the environment's namespace first, which it reads to
       know the password again, marked pending until the Secret in `ehos-data`, which it never
       reads, is written with the same password;
    2. the two `DatabaseRole`s;
    3. the schema, as an entry of the resource's `apps` `Database`, which it adds to and never
       removes from;
    4. the rule that lets the application's pods reach the instance;
    5. once CloudNativePG reports the roles applied for their current generation, and the schema
       applied, the grants Job.

  It reports the condition `DataReady`: `True` once the grants Job has succeeded, or for a
  deployment that needs no database; `False` with the step it stopped at otherwise.
  The instance's managing role's password is kept in OpenBao before its Secret is made, and the
  Secret made from what OpenBao kept (D-159). Once the data is in place, OpenBao's connection to the
  instance, written from that password when OpenBao has none, and the binding's two OpenBao roles a
  person's session's credential is issued on (D-116), reported as `SessionsReady`, which holds
  nothing else back; written again when they change, and looked at every ten minutes.

  Once the data is in place, so a migration never runs before the grants, it applies what
  `Ehos.Operator.Workload` lists: `SECRET_KEY_BASE`'s Secret, made once; for a workload that
  signs people in (its spec has `signIn`, D-69), reads the people (`people: read`, D-81) or
  sends mail (`mail`, D-140), its
  client key's Secret, made once too, whose
  public half it reports as `clientKey` (D-68), or `SignInKeyInvalid` when the Secret holds no
  such key; a `Service` per entry the deployment serves; an `Ingress` per public one; the rule
  admitting the ingress controller to them; and the `Deployment`, whose pods name the client
  key's `kid`; before the `Deployment`, for a deployment whose spec has `secrets` (D-99), their
  Secret, read from OpenBao with the operator's own role and written once, immutable
  (`SecretsUnavailable` while OpenBao does not answer, `SecretNotFound` for a version it does not
  hold), and, once the spec is the one last available, the removal of the application's secrets'
  Secrets it no longer names. A `Service` or an `Ingress` carrying the workload's labels
  that the spec no longer names is removed. It reports the condition `Ready`: `True` once all of it is applied, `False`
  with the step it stopped at otherwise. Periodic reconciliation, every 30 seconds, tries again.

  How the rollout went is `Ehos.Operator.Rollout`'s to say (D-65): each pass reads the `Deployment`
  before it applies anything, to see whether the spec's rollout stalled, and again after, to
  write `image`, `Available` and `Progressing`, and the spec once it is available,
  `lastAvailable`. A rollout reported stalled is recorded, `stalled`, and the
  workload made from `lastAvailable` is applied in place of the spec's from then on, until a new
  spec; with none, the spec's `Deployment` is scaled to zero, which stops its migration.

  The status keeps the grants Job that succeeded, `grantsJob`, so a later pass writes no password
  and runs no Job again, and the Job may go with its TTL. A Job that failed is removed with the passwords' copies, which is the one cause the
  operator can remove, since it cannot read the passwords in `ehos-data`: the next pass writes new
  ones in both places and runs it again.

  A deployment carries the operator's finalizer. When it is deleted, the operator first ends the
  sessions on its binding, removing its two OpenBao roles and revoking every credential issued on
  them, and waits while OpenBao does not answer; then it removes what it
  made in the environment's namespace, the workload, its Services, routes and keys, the network
  rules, the grants Jobs and the passwords' copies that carry the application's labels, whatever
  their names, and those it names, whatever their labels.
  It keeps what holds data in `ehos-data`: the roles, their passwords and the schema are kept, as
  their objects' reclaim policies say (D-54). Deploying the application there again writes new
  passwords, which CloudNativePG reloads. D-100: a deployment whose spec asks its data dropped, in
  an environment that says it is ephemeral, has its schema, roles and passwords dropped first,
  unless another deployment names the same schema.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Cluster.{SecretStore, SessionStore}
  alias Ehos.Operator.{Binding, Condition, EgressProxy, Environment, Kube, Rollout, Workload}

  @finalizer "ehos.empowered.house/deployment"
  @data Binding.data_namespace()
  # On a password's copy until the Secret in ehos-data is known to hold the same password.
  # D-159: how often a pass looks again at OpenBao's connection to an instance and a binding's
  # roles there, when what it would write has not changed.
  @sessions_recheck_seconds 600
  @sessions_retry_seconds 60
  # Where the installation's administrator reads the steps an upgraded installation needs.
  @sessions_guide ~s|the installation guide's "Give OpenBao what database sessions need"|
  @pending "ehos.empowered.house/pending"
  # What the operator makes for a deployment in the environment's namespace, removed with it: the
  # workload first, so nothing runs while the rest goes.
  @made [
    {"apps/v1", "Deployment"},
    {"networking.k8s.io/v1", "Ingress"},
    {"v1", "Service"},
    {"networking.k8s.io/v1", "NetworkPolicy"},
    {"batch/v1", "Job"},
    {"v1", "Secret"}
  ]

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
           {:ok, settings} <- settings(),
           {:ok, workload} <- Workload.from_deployment(axn.resource),
           {:ok, namespace_uid} <- environment(axn.conn, workload.environment, settings),
           {:ok, workload} <- typed(axn.conn, workload),
           {:ok, axn} <- data(axn, workload.binding, settings),
           {:ok, axn, source} <- rollout(axn, workload),
           {:ok, applied, source} <- source_workload(axn, workload, source),
           {:ok, client_key, move} <-
             applied_workload(axn, applied, settings, source, namespace_uid) do
        axn = axn |> observed(applied, source) |> client_key(client_key)

        # D-117, #828: after the rollout is observed, so a move that waits holds nothing back.
        case move.() do
          :ok -> {:ok, axn}
          {:error, reason, message} -> {:error, axn, reason, message}
        end
      else
        # Before the data was looked at: neither is ready, for the same reason.
        {:error, reason, message} ->
          {:error, condition(axn, "DataReady", "False", reason, message), reason, message}

        {:error, %Axn{} = axn, reason, message} ->
          {:error, axn, reason, message}
      end

    case result do
      {:ok, axn} ->
        axn
        |> condition(
          "Ready",
          "True",
          "Applied",
          "The workload, its Services and routes are applied."
        )
        |> announce(action)

      {:error, axn, reason, message} ->
        Logger.info("Deployment #{axn.resource["metadata"]["name"]}: #{reason}: #{message}")

        axn
        # A key the Secret no longer holds is not reported as the client's.
        |> then(&if(reason == "SignInKeyInvalid", do: client_key(&1, nil), else: &1))
        |> condition("Ready", "False", reason, message)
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

  defp settings do
    case Keyword.fetch(Application.get_env(:ehos, Ehos.Operator, []), :environment) do
      {:ok, %Environment{} = settings} -> {:ok, settings}
      _none -> {:error, "NotConfigured", "The operator has no settings for deployments."}
    end
  end

  # The data binding, reported as DataReady, and done before the workload, whose migration needs
  # its grants. `hold/1` has run first, so a deployment with no database carries the finalizer too.
  defp data(axn, nil, _settings),
    do:
      {:ok,
       condition(axn, "DataReady", "True", "NoDatabase", "The deployment needs no database.")}

  defp data(axn, binding, settings) do
    case provision(axn.conn, binding, settings, granted(axn.resource)) do
      {:ok, job} ->
        {:ok,
         axn
         |> granted(job)
         |> condition(
           "DataReady",
           "True",
           "Provisioned",
           "The schema, its two roles and their grants are in place."
         )
         |> sessions_offered(binding, settings)}

      {:error, reason, message} ->
        {:error, condition(axn, "DataReady", "False", reason, message), reason, message}
    end
  end

  # D-65: what the Deployment says before this pass applies anything. A rollout of the current
  # spec that it reports stalled is recorded, and the spec that was last available is applied in
  # its place from now on, or, with none, the spec's Deployment with no replica.
  defp rollout(%Axn{resource: resource} = axn, workload) do
    case deployment(axn.conn, workload) do
      {:ok, current} ->
        case Rollout.next(resource, current) do
          {:stalled, source} ->
            Logger.warning("Deployment #{resource["metadata"]["name"]}: its rollout stalled")
            {:ok, Axn.update_status(axn, &Rollout.stall(&1, resource)), source}

          {:ok, source} ->
            {:ok, axn, source}
        end

      {:error, reason} ->
        {:error, axn, "DeploymentNotRead", describe(reason)}
    end
  end

  # The workload's Deployment, or nil when there is none yet.
  defp deployment(conn, workload) do
    case Kube.impl().get(
           conn,
           "apps/v1",
           "Deployment",
           Workload.namespace(workload),
           workload.application
         ) do
      {:ok, deployment} -> {:ok, deployment}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  # The workload made from the spec, or from the one put back in its place. A kept spec this
  # version of the operator would not make anything from, or one that asks to be seeded where the
  # environment does not say it is ephemeral (D-98), leaves the stalled one with no replica: its
  # migration is not run again either way.
  defp source_workload(axn, workload, {:restore, spec} = source) do
    with {:ok, restored} <- Workload.from_deployment(Map.put(axn.resource, "spec", spec)),
         {:ok, restored} <- typed(axn.conn, restored) do
      # D-135 (#902): only the hosts both specs name. One the stalled deployment dropped is refused
      # at once; one it added, only once its rollout is available.
      {:ok, %{restored | egress: Enum.filter(restored.egress, &(&1 in workload.egress))}, source}
    else
      # The environment could not be asked: this pass fails, and the next one asks again.
      {:error, "EnvironmentNotReady", _message} = error ->
        error

      {:error, reason, message} ->
        Logger.warning(
          "The spec kept for #{axn.resource["metadata"]["name"]}: #{reason}: #{message}"
        )

        source_workload(axn, workload, :scaled_to_zero)
    end
  end

  # With no replica, its proxy has nothing to serve, and no host a stalled spec added is admitted
  # (D-135, #902).
  defp source_workload(_axn, workload, :scaled_to_zero),
    do: {:ok, %{workload | egress: []}, :scaled_to_zero}

  defp source_workload(_axn, workload, source), do: {:ok, workload, source}

  # D-55, D-65: what the Deployment, as this pass left it, and its pods report goes into the
  # status, with the spec kept once it is available. When either cannot be read, this pass reports
  # nothing, and the status keeps what the last one said.
  defp observed(%Axn{resource: resource} = axn, workload, source) do
    namespace = Workload.namespace(workload)

    with {:ok, current} <- deployment(axn.conn, workload),
         {:ok, pods} <-
           Kube.impl().list(axn.conn, "v1", "Pod", namespace, Workload.selector(workload)) do
      observation = Rollout.observe(current, pods)
      now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      Axn.update_status(axn, &Rollout.status(&1, resource, source, observation, now))
    else
      {:error, reason} ->
        Logger.warning("Observing #{resource["metadata"]["name"]}'s rollout: #{describe(reason)}")
        axn
    end
  end

  # The data is in place by now, and its condition and grants Job stay in the status whatever the
  # workload's step answers: a pass that loses them would run the grants again.
  defp applied_workload(axn, workload, settings, source, namespace_uid) do
    case workload(axn.conn, axn.resource, workload, settings, source, namespace_uid) do
      {:error, reason, message} -> {:error, axn, reason, message}
      applied -> applied
    end
  end

  # D-55, D-56: what the workload runs with first, then its addresses, then the workload itself.
  # Names the spec no longer carries go, so a removed entry takes its Service and route with it.
  # D-117: the addresses are in ehos-addresses; one an earlier version made in the environment's
  # namespace goes once its successor has its certificate: the move it returns, which the caller
  # runs once the rollout is observed (`moved/4`, #828).
  defp workload(conn, resource, workload, settings, source, namespace_uid) do
    services = Workload.services(workload)
    addresses = Workload.addresses(workload, settings, namespace_uid)

    address_names =
      for {_host_label, service, _ingress} <- addresses, do: service["metadata"]["name"]

    host_labels = for {host_label, _service, _ingress} <- addresses, do: host_label

    # Stale names go first, so another application waiting for one is not held up by the rest of
    # this pass failing.
    with {:ok, found_services} <- managed(conn, workload, "v1", "Service"),
         {:ok, found_ingresses} <- managed(conn, workload, "networking.k8s.io/v1", "Ingress"),
         {:ok, found_addresses} <- addressed(conn, workload),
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
         :ok <- stale_addresses(conn, workload, found_addresses, address_names),
         # An address's name is its host's, which its Service's is: the check covers both.
         :ok <- names_free(workload, "Service", found_services, object_names(services)),
         :ok <- secret_key_base(conn, workload),
         :ok <- secrets_written(conn, workload),
         {:ok, client_key} <- sign_in_key(conn, workload),
         :ok <- each(services, &applied(conn, &1, "ServiceNotApplied")),
         :ok <- each(addresses, &address_applied(conn, &1)),
         :ok <- ingress_rule(conn, workload, settings),
         :ok <- egress_proxy(conn, workload, settings),
         :ok <-
           applied(
             conn,
             workload
             |> Workload.deployment(settings)
             |> client_key_kid(client_key)
             |> Rollout.mark(resource, source),
             "DeploymentNotApplied"
           ),
         :ok <- secrets_pruned(conn, resource, workload),
         do: {:ok, client_key, fn -> moved(conn, workload, found_ingresses, addresses) end}
  end

  # The Service first, so the route never names one that is not there.
  defp address_applied(conn, {_host_label, service, ingress}) do
    with :ok <- applied(conn, service, "AddressNotApplied"),
         do: applied(conn, ingress, "AddressNotApplied")
  end

  # D-117 (#828): the address an earlier version made for an entry in the environment's namespace,
  # and its certificate, go once the entry's address in ehos-addresses has its own certificate, so
  # the entry is served throughout. Until then both are, and the deployment says why it waits: on
  # an installation whose CA does not yet issue in ehos-addresses, for as long as that lasts.
  defp moved(conn, workload, found_ingresses, addresses) do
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
        case Kube.impl().get(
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

  # D-99: the secrets the deployment resolved, read from OpenBao with the operator's own role and
  # written once, immutable, under a name their versions make; a pass that finds it reads nothing.
  # With OpenBao down, the workload keeps the Secret it runs with, and this pass waits (FM-29).
  defp secrets_written(_conn, %Workload{secrets: []}), do: :ok

  defp secrets_written(conn, workload) do
    name = Workload.secrets_name(workload)

    case Kube.impl().get(conn, "v1", "Secret", Workload.namespace(workload), name) do
      {:ok, _secret} ->
        :ok

      {:error, :not_found} ->
        with {:ok, values} <- secret_values(workload), do: secrets_created(conn, workload, values)

      {:error, reason} ->
        {:error, "SecretsNotWritten", describe(reason)}
    end
  end

  defp secrets_created(conn, workload, values) do
    case Kube.impl().create(conn, Workload.secrets(workload, values)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "SecretsNotWritten", describe(reason)}
    end
  end

  # Each value in one login; never in a message, which names the secret and its version alone.
  defp secret_values(workload) do
    case SecretStore.session() do
      {:ok, session} ->
        Enum.reduce_while(workload.secrets, {:ok, %{}}, &secret_read(session, &1, &2))

      {:error, :unavailable} ->
        secrets_unavailable()
    end
  end

  defp secret_read(session, secret, {:ok, values}) do
    case SecretStore.read(session, secret.path, secret.version) do
      {:ok, value} -> {:cont, {:ok, Map.put(values, secret.name, value)}}
      {:error, :not_found} -> {:halt, secret_not_found(secret)}
      {:error, :unavailable} -> {:halt, secrets_unavailable()}
    end
  end

  defp secret_not_found(secret),
    do:
      {:error, "SecretNotFound",
       "Version #{secret.version} of the secret #{secret.name} is not in OpenBao."}

  defp secrets_unavailable,
    do:
      {:error, "SecretsUnavailable",
       "OpenBao did not answer; the workload keeps the secrets it runs with."}

  # D-99: once the workload has rolled, its spec the one last available, the Secrets of its secrets
  # it no longer names; until then, pods of the rollout under way, or of the one before it, may
  # still start with them.
  defp secrets_pruned(conn, %{"spec" => spec} = resource, workload) do
    if get_in(resource, ["status", "lastAvailable"]) == spec,
      do: secrets_pruned(conn, workload, Workload.secrets_name(workload)),
      else: :ok
  end

  defp secrets_pruned(conn, workload, keep) do
    namespace = Workload.namespace(workload)

    case Kube.impl().list(conn, "v1", "Secret", namespace, Workload.secrets_selector(workload)) do
      {:ok, secrets} ->
        secrets
        |> Enum.map(& &1["metadata"]["name"])
        |> Enum.reject(&(&1 == keep))
        |> each(&deleted(conn, "v1", "Secret", namespace, &1, "SecretsNotPruned"))

      {:error, reason} ->
        {:error, "SecretsNotPruned", describe(reason)}
    end
  end

  defp object_names(manifests), do: Enum.map(manifests, & &1["metadata"]["name"])

  # D-117: every application's addresses in the environment, from ehos-addresses, one entry per
  # address: its Service, and whether its Ingress is there too, by which a stale one goes whole.
  defp addressed(conn, workload) do
    labels = Workload.environment_labels(workload)
    namespace = Workload.addresses_namespace()

    with {:ok, services} <- listed(conn, "v1", "Service", namespace, labels, "AddressNotApplied"),
         {:ok, ingresses} <-
           listed(conn, "networking.k8s.io/v1", "Ingress", namespace, labels, "AddressNotApplied") do
      by_name = Map.new(services ++ ingresses, &{&1["metadata"]["name"], &1})
      {:ok, Map.values(by_name)}
    end
  end

  defp listed(conn, api_version, kind, namespace, labels, reason) do
    case Kube.impl().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} -> {:ok, objects}
      {:error, error} -> {:error, reason, "Listing #{kind} in #{namespace}: #{describe(error)}"}
    end
  end

  # This application's addresses its spec no longer names, or that an environment of the same name
  # made before this one left: the Ingress first, which takes its certificate with it (cert-manager
  # owns the certificate's Secret, the Ingress the certificate), then the Service.
  defp stale_addresses(conn, workload, found, keep) do
    found
    |> Enum.filter(&ours?(&1, workload))
    |> Enum.map(& &1["metadata"]["name"])
    |> Enum.reject(&(&1 in keep))
    |> each(&address_removed(conn, &1, "AddressNotApplied"))
  end

  defp address_removed(conn, name, reason) do
    namespace = Workload.addresses_namespace()

    with :ok <- deleted(conn, "networking.k8s.io/v1", "Ingress", namespace, name, reason),
         do: deleted(conn, "v1", "Service", namespace, name, reason)
  end

  # What the operator made of a kind in the environment, for every application there.
  defp managed(conn, workload, api_version, kind) do
    namespace = Workload.namespace(workload)
    labels = Workload.environment_labels(workload)

    case Kube.impl().list(conn, api_version, kind, namespace, labels) do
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
        holder =
          case application_of(object) do
            nil -> "held by an object with no application's label"
            application -> "#{application}'s"
          end

        {:error, "NameTaken",
         "#{kind} #{name} is #{holder} in #{workload.environment}, so " <>
           "#{workload.application} cannot have an entry of that name."}
    end
  end

  defp ours?(object, workload), do: application_of(object) == workload.application

  defp application_of(object),
    do: get_in(object, ["metadata", "labels", Binding.application_label()])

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

  defp certificate_removed(conn, "Ingress", namespace, name, reason),
    do: deleted(conn, "v1", "Secret", namespace, Workload.tls_secret_name(name), reason)

  defp certificate_removed(_conn, _kind, _namespace, _name, _reason), do: :ok

  # D-56: made once, and never rewritten, so a restart keeps the sessions it signed. A pass that
  # finds it reads it, rather than asking to write a new key the API server would refuse.
  defp secret_key_base(conn, workload) do
    name = Workload.secret_key_base_name(workload)

    case Kube.impl().get(conn, "v1", "Secret", Workload.namespace(workload), name) do
      {:ok, _secret} ->
        :ok

      {:error, :not_found} ->
        case Kube.impl().create(conn, Workload.secret_key_base(workload)) do
          result when result in [:ok, {:error, :already_exists}] -> :ok
          {:error, reason} -> {:error, "SecretNotWritten", describe(reason)}
        end

      {:error, reason} ->
        {:error, "SecretNotWritten", describe(reason)}
    end
  end

  # D-64, D-68, D-69, D-81: a workload that signs people in or reads the people has a client key,
  # made once like SECRET_KEY_BASE and never rewritten, so a redeploy keeps the client's key; its
  # public half is what the pass reports. One that does neither has no key reported, and any key
  # it had is left until the deployment goes. A Secret that is not D-68's key is reported, never
  # replaced.
  defp sign_in_key(conn, workload) do
    if Workload.client?(workload),
      do: kept_sign_in_key(conn, workload),
      else: {:ok, nil}
  end

  defp kept_sign_in_key(conn, workload) do
    name = Workload.sign_in_key_name(workload)
    namespace = Workload.namespace(workload)

    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, secret} -> secret |> stored_key() |> public_key()
      {:error, :not_found} -> new_sign_in_key(conn, workload, namespace, name)
      {:error, reason} -> {:error, "SignInKeyNotRead", describe(reason)}
    end
  end

  # The key made here is the one reported; when another pass made one first, that one, read back.
  defp new_sign_in_key(conn, workload, namespace, name) do
    secret = Workload.sign_in_key(workload)

    case Kube.impl().create(conn, secret) do
      :ok ->
        public_key(secret["stringData"][Workload.sign_in_key_file()])

      {:error, :already_exists} ->
        case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
          {:ok, secret} -> secret |> stored_key() |> public_key()
          {:error, reason} -> {:error, "SignInKeyNotRead", describe(reason)}
        end

      {:error, reason} ->
        {:error, "SignInKeyNotWritten", describe(reason)}
    end
  end

  # The JSON of the key, from the base64 the API server keeps.
  defp stored_key(%{"data" => %{} = data}) do
    with {:ok, encoded} when is_binary(encoded) <- Map.fetch(data, Workload.sign_in_key_file()),
         {:ok, json} <- Base.decode64(encoded) do
      json
    else
      _invalid -> nil
    end
  end

  defp stored_key(_secret), do: nil

  defp public_key(json) do
    case is_binary(json) && Workload.public_key(json) do
      {:ok, public} ->
        {:ok, public}

      _invalid ->
        {:error, "SignInKeyInvalid", "The client key's Secret does not hold D-68's key."}
    end
  end

  # D-68: the pods name the key they were started with, so a key made again, after its Secret was
  # deleted, rolls them out: a running pod keeps the file it mounted, and the kubelet stops
  # watching an immutable Secret.
  defp client_key_kid(deployment, nil), do: deployment

  defp client_key_kid(deployment, %{"kid" => kid}) do
    deployment
    |> update_in(["spec", "template", "metadata"], &Map.put_new(&1, "annotations", %{}))
    |> put_in(
      ["spec", "template", "metadata", "annotations", "ehos.empowered.house/client-key"],
      kid
    )
  end

  # D-68: the public JWK the governance plane reads, or none for a workload that signs nobody in.
  # A key that changes is said so: it is replaced only by deleting its Secret.
  defp client_key(axn, nil),
    do: Axn.update_status(axn, &Map.delete(&1, "clientKey"))

  defp client_key(%Axn{resource: resource} = axn, %{"kid" => new} = public) do
    case get_in(resource, ["status", "clientKey", "kid"]) do
      kid when is_binary(kid) and kid != new ->
        Logger.warning(
          "Deployment #{resource["metadata"]["name"]}: its client key changed, " <>
            "from kid #{kid} to #{new}"
        )

      _same ->
        :ok
    end

    Axn.update_status(axn, &Map.put(&1, "clientKey", public))
  end

  # Without a public entry there is no rule, and one an earlier spec had goes; the binding's rule
  # and the rule to the workload's egress proxy, which carry the same labels, stay.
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

  # D-135 (#918): the workload's egress proxy in ehos-egress, for the hosts the source spec names,
  # and the rule admitting its pods to it, before the workload starts with the proxy's address; with
  # no host, the proxy and the rule go. A write the admission policy refuses, as during an upgrade
  # before the policy and the operator agree on the image, fails this pass, and the next one tries
  # again.
  defp egress_proxy(conn, %Workload{egress: []} = workload, _settings) do
    namespace = Workload.namespace(workload)
    name = Workload.egress_policy_name(workload)

    # Read first, so a pass that finds nothing to remove writes nothing.
    with :ok <- egress_removed(conn, Workload.labels(workload), "EgressProxyNotApplied") do
      case Kube.impl().get(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, name) do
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
  end

  defp egress_proxy(conn, workload, settings) do
    with :ok <- egress_pull_credential(conn, settings),
         :ok <-
           each(
             EgressProxy.objects(workload, settings),
             &applied(conn, &1, "EgressProxyNotApplied")
           ) do
      applied(conn, Workload.egress_policy(workload), "EgressProxyNotApplied")
    end
  end

  # D-55: the installation's pull credential, copied into ehos-egress as into every environment, for
  # the proxies' pods; only the operator writes there (D-135). Without one, a copy an earlier
  # credential left goes, as an environment's does.
  defp egress_pull_credential(conn, %Environment{pull_credential: nil}) do
    namespace = Workload.egress_namespace()
    name = Environment.pull_secret_name()

    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:error, :not_found} -> :ok
      {:ok, _copy} -> deleted(conn, "v1", "Secret", namespace, name, "EgressProxyNotApplied")
      {:error, error} -> {:error, "EgressProxyNotApplied", "Secret #{name}: #{describe(error)}"}
    end
  end

  # The path is EHOS_PULL_CREDENTIAL_FILE, which the chart sets to the file it mounts, never input
  # from a request or an object.
  # sobelow_skip ["Traversal.FileModule"]
  defp egress_pull_credential(conn, %Environment{pull_credential: path}) do
    with {:ok, document} <- File.read(path),
         {:ok, %{"auths" => auths}} when is_map(auths) <- Jason.decode(document) do
      applied(conn, EgressProxy.pull_secret(document), "EgressProxyNotApplied")
    else
      {:error, reason} when is_atom(reason) ->
        {:error, "EgressProxyNotApplied",
         "The pull credential at #{path} cannot be read: #{:file.format_error(reason)}"}

      _not_a_credential ->
        {:error, "EgressProxyNotApplied",
         "The pull credential at #{path} is not a .dockerconfigjson document."}
    end
  end

  # The application's egress proxy in its environment, found by its labels in ehos-egress: the
  # proxy first, so no pod runs on without its rule, then its rule, address and configuration.
  defp egress_removed(conn, labels, reason) do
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

  # Reads what carries the workload's labels, and removes what `keep?` does not keep: a list, not a
  # write, on a pass that finds nothing to remove.
  defp pruned(conn, workload, api_version, kind, keep?) do
    namespace = Workload.namespace(workload)

    case Kube.impl().list(conn, api_version, kind, namespace, Workload.labels(workload)) do
      {:ok, objects} ->
        objects
        |> Enum.map(& &1["metadata"]["name"])
        |> Enum.reject(keep?)
        |> each(&deleted(conn, api_version, kind, namespace, &1, "#{kind}NotApplied"))

      {:error, reason} ->
        {:error, "#{kind}NotApplied", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end

  # The grants Job that last succeeded, which the status keeps once the Job is gone (its TTL).
  defp granted(%{"status" => %{"grantsJob" => job}}) when is_binary(job), do: job
  defp granted(_resource), do: nil

  defp granted(axn, job), do: Axn.update_status(axn, &Map.put(&1, "grantsJob", job))

  # Once the grants for this binding and image have succeeded, a pass checks what the operator
  # made and writes nothing it wrote before, and runs no Job again.
  defp provision(conn, binding, settings, granted) do
    job = Binding.job_name(binding, settings)
    granted? = granted == job

    with :ok <- owned(conn, binding),
         {:ok, instance} <- supported(conn, binding),
         :ok <- passwords(conn, binding),
         :ok <- roles(conn, binding, settings),
         :ok <- schema(conn, binding),
         :ok <- sessions(conn, binding, instance),
         :ok <- applied(conn, Binding.network_policy(binding), "NetworkPolicyNotApplied") do
      if granted?, do: {:ok, job}, else: grant(conn, binding, settings, granted, instance)
    end
  end

  defp grant(conn, binding, settings, granted, instance) do
    with :ok <- created_by_cloudnativepg(conn, binding),
         :ok <- let_go(conn, binding, instance),
         do: grants(conn, binding, settings, granted)
  end

  # D-55: the roles of this schema are this binding's, or nobody's yet. A deployment naming
  # another's schema, which the definition and the governance plane already refuse, would
  # otherwise replace its password. Both roles' objects are read: either one labelled for another
  # binding refuses it, and one labelled for this binding makes the schema this binding's.
  defp owned(conn, binding) do
    with {:ok, owner} <- role_object(conn, binding, :owner),
         {:ok, app} <- role_object(conn, binding, :app) do
      if owner == :none and app == :none, do: unclaimed(conn, binding), else: :ok
    end
  end

  defp role_object(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, %{"metadata" => metadata}} ->
        labels = metadata["labels"] || %{}

        if labels[Binding.application_label()] == binding.application and
             labels[Environment.environment_label()] == binding.environment,
           do: {:ok, :ours},
           else: {:error, "RoleTaken", "The roles of #{binding.schema} are another binding's."}

      {:error, :not_found} ->
        {:ok, :none}

      {:error, reason} ->
        {:error, "RoleNotApplied", describe(reason)}
    end
  end

  # Neither role has an object, so no binding holds the schema now. The roles, their passwords in
  # ehos-data and the schema are kept when their objects go (D-54), and the schema is added only
  # once both roles' objects exist: a schema in the apps Database here is a binding's retained
  # data, whose roles CloudNativePG would take over with this binding's passwords. The operator
  # cannot read PostgreSQL, and CloudNativePG reports only the roles it has objects for, so the
  # schema is what it can see.
  defp unclaimed(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} ->
        database |> get_in(["spec", "schemas"]) |> List.wrap() |> left(binding, name)

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "SchemaNotAdded", describe(reason)}
    end
  end

  defp left(schemas, binding, database) do
    owner = entry(binding)["owner"]

    case Enum.find(schemas, &(&1["name"] == binding.schema)) do
      nil ->
        :ok

      %{"owner" => ^owner} ->
        {:error, "SchemaLeft",
         "The schema #{binding.schema} is in #{database} without its roles' objects: its data " <>
           "was kept from a binding whose DatabaseRoles are gone. A person restores them, " <>
           "labelled for their binding, before it is provisioned again."}

      _another_owner ->
        {:error, "SchemaTaken", "The schema #{binding.schema} is owned by another role."}
    end
  end

  # The environment's namespace is the operator's, and not being deleted, and it holds the
  # operator's copy of the pull credential when the installation has one: a pod made before the
  # copy cannot pull, and a workload's first rollout would stall on it (#224). Its uid names the
  # environment's addresses (D-117, #828).
  defp environment(conn, environment, settings) do
    namespace = Environment.namespace_name(environment)

    case Kube.impl().get(conn, "v1", "Namespace", nil, namespace) do
      {:ok, existing} ->
        cond do
          not Environment.ours?(existing, environment) ->
            {:error, "EnvironmentNotReady",
             "The namespace #{namespace} is not the environment's."}

          is_map_key(existing["metadata"], "deletionTimestamp") ->
            {:error, "EnvironmentNotReady", "The namespace #{namespace} is being deleted."}

          true ->
            pulled(conn, environment, existing, settings)
        end

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's namespace #{namespace} is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", describe(reason)}
    end
  end

  # The environment's type, read from its EhosEnvironment, never the deployment's spec, which its
  # pods' PriorityClass follows (D-143, #1039); one not found names no class. D-98's second check
  # too: the governance plane seeds in an ephemeral environment only, and the operator refuses a
  # seed anywhere else, should a spec that asks for one reach another. One that says nothing, or is
  # not found, is not ephemeral; an environment's type does not change.
  defp typed(conn, %Workload{environment: environment} = workload) do
    case {ephemeral(conn, environment), workload.seed} do
      {:ephemeral, _seed} ->
        {:ok, of_type(workload, :ephemeral)}

      {:not_ephemeral, nil} ->
        {:ok, of_type(workload, :production)}

      {:not_ephemeral, _seed} ->
        {:error, "SeedRefused",
         "The deployment asks to be seeded in #{environment}, which is not ephemeral: " <>
           "only an ephemeral environment is seeded."}

      {:not_found, nil} ->
        {:ok, workload}

      {:not_found, _seed} ->
        {:error, "SeedRefused",
         "The deployment asks to be seeded in #{environment}, whose EhosEnvironment is not found."}

      {{:error, reason}, _seed} ->
        {:error, "EnvironmentNotReady", "EhosEnvironment #{environment}: #{describe(reason)}"}
    end
  end

  defp of_type(workload, type) do
    binding = workload.binding && %{workload.binding | environment_type: type}
    %{workload | environment_type: type, binding: binding}
  end

  defp pulled(conn, environment, %{"metadata" => metadata}, settings) do
    with :ok <- pull_copy(conn, environment, metadata["name"], settings),
         do: {:ok, metadata["uid"]}
  end

  defp pull_copy(_conn, _environment, _namespace, %Environment{pull_credential: nil}), do: :ok

  defp pull_copy(conn, environment, namespace, %Environment{}) do
    secret = Environment.pull_secret_name()

    case Kube.impl().get(conn, "v1", "Secret", namespace, secret) do
      {:ok, copy} ->
        if Environment.ours?(copy, environment),
          do: :ok,
          else:
            {:error, "EnvironmentNotReady",
             "#{secret} in #{namespace} is not the operator's copy of the pull credential: " <>
               "once nothing else pulls with it, delete it, and the operator writes its own."}

      {:error, :not_found} ->
        {:error, "EnvironmentNotReady",
         "The environment's copy of the pull credential, #{secret}, is not made yet."}

      {:error, reason} ->
        {:error, "EnvironmentNotReady", "#{secret} in #{namespace}: #{describe(reason)}"}
    end
  end

  # D-55: a password is written once into ehos-data, which the operator may not read, and its copy
  # into the environment, which it may. The copy is the one it knows the password by: without it,
  # a new password replaces both.
  defp passwords(conn, binding) do
    each([:owner, :app], &password(conn, binding, &1))
  end

  defp password(conn, binding, role) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} ->
        with {:ok, password} <- known(copy), do: found(conn, binding, role, copy, password)

      {:error, :not_found} ->
        replaced(conn, binding, role, Binding.new_password())

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # Anyone who writes in the environment writes the copy: only a password the operator could have
  # made is taken, and never said, since it goes on into ehos-data and into a request's body.
  defp known(%{"data" => %{"password" => encoded}}) do
    case Base.decode64(encoded) do
      {:ok, password} ->
        if password =~ ~r/\A[A-Za-z0-9_-]{43}\z/,
          do: {:ok, password},
          else:
            {:error, "PasswordNotWritten",
             "A password's copy holds no password the operator made."}

      :error ->
        {:error, "PasswordNotWritten", "A password's copy is not base64."}
    end
  end

  defp known(_copy), do: {:error, "PasswordNotWritten", "A password's copy holds no password."}

  defp found(conn, binding, role, copy, password) do
    if get_in(copy, ["metadata", "annotations", @pending]) == "true",
      do: confirmed(conn, binding, role, copy, password),
      else: written(conn, binding, role, copy, password)
  end

  # The copy is there and confirmed: the Secret in ehos-data holds its password, unless someone
  # deleted it, and a create that finds the name taken says so without reading it.
  defp written(conn, binding, role, copy, password) do
    case Kube.impl().create(conn, Binding.password(binding, role, password, @data)) do
      result when result in [:ok, {:error, :already_exists}] ->
        connection(conn, binding, role, copy, password)

      {:error, reason} ->
        {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  # D-56: the copy holds the role's connection, which the workload is given as DATABASE_URL. A copy
  # made before it did, or holding another, is given the one its password makes.
  defp connection(conn, binding, role, %{"metadata" => %{"name" => name}} = copy, password) do
    uri = Base.encode64(Binding.uri(binding, role, password))

    if get_in(copy, ["data", "uri"]) == uri do
      :ok
    else
      case Kube.impl().merge(conn, copy, %{"data" => %{"uri" => uri}}) do
        :ok -> :ok
        {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
      end
    end
  end

  # The copy first, marked pending, then what it holds once read back: a pass whose create finds the
  # copy made by another stops before ehos-data, and one that reads back a copy another pass made
  # since writes that copy's password, never its own, so ehos-data is only ever written from a copy.
  defp replaced(conn, binding, role, password) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    copy =
      binding
      |> Binding.password(role, password, namespace)
      |> put_in(["metadata", "annotations"], %{@pending => "true"})

    with :ok <- copied(conn, copy),
         {:ok, copy} <- read_back(conn, namespace, name),
         {:ok, password} <- known(copy) do
      found(conn, binding, role, copy, password)
    end
  end

  defp copied(conn, %{"metadata" => %{"name" => name}} = copy) do
    case Kube.impl().create(conn, copy) do
      :ok ->
        :ok

      {:error, :already_exists} ->
        {:error, "PasswordNotWritten", "#{name} is being written by another pass."}

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp read_back(conn, namespace, name) do
    case Kube.impl().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} -> {:ok, copy}
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # A pending copy's password may not be the one ehos-data holds: a pass stopped, or a call timed
  # out, between writing the copy and writing ehos-data. Whatever ehos-data holds is replaced with
  # the copy's password, and only then is the copy confirmed. A pass that stops on the way leaves
  # it pending for the next, which writes the same password again, never a new one.
  defp confirmed(conn, binding, role, %{"metadata" => %{"name" => name}} = copy, password) do
    confirmation = %{
      "metadata" => %{"annotations" => %{@pending => nil}},
      "data" => %{"uri" => Base.encode64(Binding.uri(binding, role, password))}
    }

    with :ok <- deleted(conn, "v1", "Secret", @data, name, "PasswordNotWritten"),
         :ok <- created(conn, Binding.password(binding, role, password, @data)) do
      case Kube.impl().merge(conn, copy, confirmation) do
        :ok -> :ok
        {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
      end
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

  # D-149: the instance runs PostgreSQL 16 or later, as CloudNativePG reports it, before the roles
  # are written: before 16, pg_use_reserved_connections is not there, and a role that may make
  # roles may grant itself any but the superuser, the server's programs and files among them.
  defp supported(conn, binding) do
    name = binding.resource

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Cluster", @data, name) do
      {:ok,
       %{
         "metadata" => %{"uid" => uid},
         "status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}
       }}
      when is_integer(version) and version >= 16 and is_binary(uid) ->
        {:ok, uid}

      {:ok, %{"status" => %{"pgDataImageInfo" => %{"majorVersion" => version}}}}
      when is_integer(version) ->
        {:error, "InstanceUnsupported",
         "The instance #{name} runs PostgreSQL #{version}; EHOS needs 16 or later (D-149)."}

      {:ok, _cluster} ->
        {:error, "Provisioning",
         "CloudNativePG has not reported the instance #{name}'s PostgreSQL version yet."}

      {:error, :not_found} ->
        {:error, "Provisioning", "The instance #{name} is not there."}

      {:error, reason} ->
        {:error, "Provisioning", "The instance #{name}: #{describe(reason)}"}
    end
  end

  # D-116, D-150: the instance's managing role, which the grants Job grants to, so it is there
  # before the Job runs. CloudNativePG makes it from its object, once: it would revoke, at each
  # reconcile, the memberships the role gets in the roles it makes. So once it is applied, the
  # instance's apps Database is marked with the instance's Cluster's uid, and only then the object
  # deleted, the role kept. A pass on a marked instance deletes an object a stopped or concurrent
  # pass left, and writes nothing else; a mark of an earlier Cluster of that name, whose role went
  # with it, counts for nothing. Its password is written once, and only here: a create that finds
  # it there keeps it, since the operator may not read it.
  defp sessions(conn, binding, instance) do
    with {:ok, database} <- apps_database(conn, binding) do
      cond do
        sessions_made?(database, instance) -> let_go_of_object(conn, binding)
        sessions_applied?(conn, binding) -> marked(conn, binding, database, instance)
        true -> sessions_written(conn, binding)
      end
    end
  end

  defp sessions_written(conn, binding) do
    with {:ok, password, kept} <- sessions_password(binding),
         :ok <- sessions_secret(conn, binding, password, kept) do
      applied(conn, Binding.sessions_role(binding.resource), "RoleNotApplied")
    end
  end

  # D-159: kept in OpenBao before the Secret is created, and read back, so whichever pass kept it
  # first, every pass writes the Secret with it, and OpenBao's connection is written from it later:
  # a pass stopped between the two loses nothing. Without OpenBao, no session is offered, and the
  # Secret alone holds it. An OpenBao that refuses, whose administrator has not given it the store
  # yet, leaves it to the Secret alone too, which the administrator copies it from. `kept` says
  # whether this pass kept it (`:now`), an earlier one did (`:before`), or OpenBao keeps none.
  defp sessions_password(binding) do
    password = Binding.new_password()

    with true <- SessionStore.enabled?(),
         {:ok, session} <- SecretStore.session(),
         {:ok, kept} <- SessionStore.keep_password(session, binding.resource, password) do
      {:ok, kept, if(kept == password, do: :now, else: :before)}
    else
      false ->
        {:ok, password, :none}

      {:error, :refused} ->
        Logger.warning(
          "OpenBao refuses to keep the password of ehos_sessions on #{binding.resource}: " <>
            "the Secret alone holds it, until the installation's administrator copies it (D-159)."
        )

        {:ok, password, :none}

      {:error, :unavailable} ->
        {:error, "SessionsUnavailable",
         "OpenBao does not answer: the role ehos_sessions on #{binding.resource} is made once " <>
           "OpenBao keeps its password (D-159)."}
    end
  end

  # A Secret made by an earlier pass that OpenBao refused, or by a version before D-159, holds
  # another password than the one this pass has just kept: OpenBao's connection will be refused
  # until the installation's administrator copies the Secret's (`connection_written/3`).
  defp sessions_secret(conn, binding, password, kept) do
    secret = Binding.sessions_password(binding.resource, password)

    case Kube.impl().create(conn, secret) do
      :ok ->
        :ok

      {:error, :already_exists} when kept == :now ->
        Logger.warning(
          "#{secret["metadata"]["name"]} was there before OpenBao kept a password for it: " <>
            "OpenBao may hold another, which the installation's administrator replaces (D-159)."
        )

        :ok

      {:error, :already_exists} ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{secret["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  # D-116, D-159: once the binding's data is in place, OpenBao's connection to its instance and the
  # binding's two roles there, reported as SessionsReady, which holds nothing else back: the
  # application runs whether people can open sessions on its data or not. A pass writes them when
  # what they are written from changed, the connection from the kept password; otherwise it looks
  # again every ten minutes, and writes the connection again if OpenBao has lost it. A pass that
  # failed is tried again after a minute, not at each pass, so that a step the installation's
  # administrator has not taken yet costs OpenBao one login a minute per deployment.
  defp sessions_offered(axn, binding, settings) do
    digest = Binding.sessions_digest(binding, settings.data_session_max_ttl)
    sessions = get_in(axn.resource, ["status", "sessions"]) || %{}

    cond do
      not SessionStore.enabled?() ->
        condition(
          axn,
          "SessionsReady",
          "False",
          "NoOpenBao",
          "The installation runs no OpenBao, so no database session is offered."
        )

      waiting?(sessions, digest) ->
        axn

      true ->
        binding
        |> sessions_engine(settings, sessions["roles"] == digest)
        |> sessions_reported(axn, digest)
    end
  end

  defp waiting?(%{"failed" => at}, _digest), do: within?(at, @sessions_retry_seconds)

  defp waiting?(%{"roles" => digest, "checked" => at}, digest),
    do: within?(at, @sessions_recheck_seconds)

  defp waiting?(_sessions, _digest), do: false

  defp within?(at, seconds) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> DateTime.diff(DateTime.utc_now(), time) < seconds
      _not_a_time -> false
    end
  end

  defp within?(_at, _seconds), do: false

  defp sessions_reported(:ok, axn, digest) do
    axn
    |> Axn.update_status(&Map.put(&1, "sessions", %{"roles" => digest, "checked" => now()}))
    |> condition(
      "SessionsReady",
      "True",
      "Offered",
      "OpenBao is connected to the instance and holds this binding's two roles."
    )
  end

  defp sessions_reported({:error, reason, message}, axn, _digest) do
    Logger.info("Deployment #{axn.resource["metadata"]["name"]}: #{reason}: #{message}")

    axn
    |> Axn.update_status(fn status ->
      Map.put(status, "sessions", Map.put(status["sessions"] || %{}, "failed", now()))
    end)
    |> condition("SessionsReady", "False", reason, message)
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp sessions_engine(binding, settings, current?) do
    with {:ok, session} <- openbao_session(),
         :ok <- sessions_connected(session, binding.resource, current?) do
      each([:read, :write], fn level ->
        name = Binding.session_role_name(binding, level)
        role = Binding.session_role(binding, level, settings.data_session_max_ttl)

        session
        |> SessionStore.put_role(name, role)
        |> openbao_result("Writing the OpenBao role #{name}")
      end)
    end
  end

  # What it is written from changed: written again, whether OpenBao holds one or not.
  defp sessions_connected(session, instance, false), do: connection_written(session, instance)

  defp sessions_connected(session, instance, true) do
    case SessionStore.connected?(session, instance) do
      {:ok, true} -> :ok
      {:ok, false} -> connection_written(session, instance)
      error -> openbao_result(error, "Reading OpenBao's connection to #{instance}")
    end
  end

  defp connection_written(session, instance) do
    case SessionStore.kept_password(session, instance) do
      {:ok, password} ->
        session
        |> SessionStore.connect(instance, Binding.sessions_connection(instance, password))
        |> connected(instance)

      {:error, :not_found} ->
        {:error, "PasswordNotKept",
         "OpenBao keeps no password for ehos_sessions on #{instance}: the installation's " <>
           "administrator copies it from the Secret #{Binding.sessions_secret_name(instance)} " <>
           "in ehos-data, as #{@sessions_guide} says (D-159)."}

      error ->
        openbao_result(error, "Reading the kept password of ehos_sessions on #{instance}")
    end
  end

  defp connected({:error, :not_connected}, instance),
    do:
      {:error, "NotConnected",
       "OpenBao refuses its connection to #{instance} as ehos_sessions: OpenBao's log says " <>
         "why. If the Secret #{Binding.sessions_secret_name(instance)} holds another password " <>
         "than OpenBao keeps, the installation's administrator copies it again, as " <>
         "#{@sessions_guide} says (D-159)."}

  defp connected(result, instance),
    do: openbao_result(result, "Writing OpenBao's connection to #{instance}")

  defp openbao_session do
    case SecretStore.session() do
      {:ok, session} -> {:ok, session}
      error -> openbao_result(error, "Logging in to OpenBao")
    end
  end

  # What OpenBao answered is in the operator's log (`SessionStore`), never in a message.
  defp openbao_result(:ok, _step), do: :ok

  defp openbao_result({:error, :refused}, step),
    do:
      {:error, "SessionsRefused",
       "#{step} failed: OpenBao refuses the operator. The installation's administrator gives " <>
         "OpenBao its policies, as #{@sessions_guide} says (D-159)."}

  defp openbao_result({:error, :unavailable}, step),
    do: {:error, "SessionsUnavailable", "#{step} failed: OpenBao did not answer as expected."}

  defp sessions_made?(database, instance),
    do: get_in(database, ["metadata", "annotations", Binding.sessions_mark()]) == instance

  defp apps_database(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} -> {:ok, database}
      {:error, reason} -> {:error, "SchemaNotAdded", "#{name}: #{describe(reason)}"}
    end
  end

  # The grants wait for the mark. Another binding's pass may have made the object again after this
  # one's was let go, between this pass's `sessions/3` and here: it goes too.
  defp let_go(conn, binding, instance) do
    with {:ok, database} <- apps_database(conn, binding) do
      if sessions_made?(database, instance),
        do: let_go_of_object(conn, binding),
        else: {:error, "Provisioning", "CloudNativePG has not made the role ehos_sessions yet."}
    end
  end

  defp sessions_applied?(conn, binding) do
    conn
    |> Kube.impl().get(
      "postgresql.cnpg.io/v1",
      "DatabaseRole",
      @data,
      Binding.sessions_object_name(binding.resource)
    )
    |> current?(&(&1["applied"] == true))
  end

  defp marked(conn, binding, database, instance) do
    changes = %{"metadata" => %{"annotations" => %{Binding.sessions_mark() => instance}}}

    case Kube.impl().merge(conn, database, changes) do
      :ok ->
        let_go_of_object(conn, binding)

      {:error, reason} ->
        {:error, "RoleNotApplied",
         "#{database["metadata"]["name"]}, marking ehos_sessions made: #{describe(reason)}"}
    end
  end

  # Read first, so a pass on a marked instance writes nothing.
  defp let_go_of_object(conn, binding) do
    name = Binding.sessions_object_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, _object} ->
        deleted(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name, "RoleNotApplied")

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "RoleNotApplied", "#{name}: #{describe(reason)}"}
    end
  end

  defp roles(conn, binding, settings) do
    each(
      [:owner, :app],
      &applied(conn, Binding.database_role(binding, &1, settings), "RoleNotApplied")
    )
  end

  # D-54: the schema is added to the resource's apps Database, whose other entries are other
  # bindings': it is read, and written back with its version, so no entry is lost to a race.
  defp schema(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:error, :not_found} ->
        schema_written(
          Kube.impl().create(conn, Binding.database(binding.resource, [entry(binding)]))
        )

      {:ok, database} ->
        add_schema(conn, database, binding)

      {:error, reason} ->
        {:error, "SchemaNotAdded", describe(reason)}
    end
  end

  defp add_schema(conn, database, binding) do
    schemas = get_in(database, ["spec", "schemas"]) || []
    entry = entry(binding)
    owner = entry["owner"]

    case Enum.find(schemas, &(&1["name"] == binding.schema)) do
      nil ->
        schema_written(
          Kube.impl().merge(conn, database, %{"spec" => %{"schemas" => schemas ++ [entry]}})
        )

      %{"owner" => ^owner} ->
        :ok

      _another_owner ->
        {:error, "SchemaTaken", "The schema #{binding.schema} is owned by another role."}
    end
  end

  defp entry(binding), do: Binding.schema_entry(binding)

  defp schema_written(:ok), do: :ok
  defp schema_written({:error, reason}), do: {:error, "SchemaNotAdded", describe(reason)}

  # The grants need both roles and the schema to exist, and the managing role, which `let_go/2`
  # waits for. A role's status is its own, and counts only for the object's current generation.
  # The Database's is every binding's: CloudNativePG does not advance its observed generation while
  # any one schema fails, so the binding's own schema's entry is what counts, and one broken binding
  # does not hold up the others.
  defp created_by_cloudnativepg(conn, binding) do
    roles_applied? =
      [:owner, :app]
      |> Enum.map(&Binding.role_object_name(binding, &1))
      |> Enum.all?(fn name ->
        conn
        |> Kube.impl().get("postgresql.cnpg.io/v1", "DatabaseRole", @data, name)
        |> current?(&(&1["applied"] == true))
      end)

    schema_applied? =
      conn
      |> Kube.impl().get(
        "postgresql.cnpg.io/v1",
        "Database",
        @data,
        Binding.database_name(binding.resource)
      )
      |> schema_applied?(binding.schema)

    if roles_applied? and schema_applied?,
      do: :ok,
      else:
        {:error, "Provisioning", "CloudNativePG has not applied the roles and the schema yet."}
  end

  defp current?({:ok, %{"metadata" => metadata, "status" => status}}, applied?)
       when is_map(status) do
    status["observedGeneration"] == metadata["generation"] and applied?.(status)
  end

  defp current?(_not_yet, _applied?), do: false

  defp schema_applied?({:ok, %{"status" => %{"schemas" => schemas}}}, schema)
       when is_list(schemas),
       do: Enum.any?(schemas, &(&1["name"] == schema and &1["applied"] == true))

  defp schema_applied?(_not_yet, _schema), do: false

  defp grants(conn, binding, settings, granted) do
    namespace = Binding.namespace(binding)
    job = Binding.grants_job(binding, settings)
    name = job["metadata"]["name"]

    case Kube.impl().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> started(Kube.impl().create(conn, job), name)
      {:ok, found} -> job_state(conn, binding, found, name, granted)
      {:error, reason} -> {:error, "GrantsNotStarted", describe(reason)}
    end
  end

  defp started(result, name) when result in [:ok, {:error, :already_exists}],
    do: {:error, "Granting", "The grants Job #{name} is starting."}

  defp started({:error, reason}, _name), do: {:error, "GrantsNotStarted", describe(reason)}

  defp job_state(conn, binding, job, name, granted) do
    status = job["status"] || %{}

    cond do
      (status["succeeded"] || 0) > 0 -> {:ok, name}
      failed?(status) and is_nil(granted) -> retried(conn, binding, name)
      failed?(status) -> kept(name, status)
      true -> running(conn, job, {"Granting", "GrantsUnschedulable", "grants"})
    end
  end

  # #892: a Job's pod the scheduler cannot place, on a node with no CPU to spare for instance,
  # waits until the Job's deadline, so its status gives the scheduler's reason rather than
  # "running". A pod that is ready, or a pod list that cannot be read, says nothing more.
  defp running(conn, job, {reason, unschedulable, kind}) do
    name = job["metadata"]["name"]

    case unscheduled(conn, job) do
      nil -> {:error, reason, "The #{kind} Job #{name} is running."}
      why -> {:error, unschedulable, "The #{kind} Job #{name} cannot be scheduled: #{why}"}
    end
  end

  # The Job's own pods, by its selector, which names its uid: not a pod of an earlier Job of the
  # same name still being deleted.
  defp unscheduled(conn, job) do
    selector = get_in(job, ["spec", "selector", "matchLabels"]) || %{}

    with true <- ((job["status"] || %{})["ready"] || 0) == 0,
         {:ok, pods} <-
           Kube.impl().list(conn, "v1", "Pod", job["metadata"]["namespace"], selector) do
      pods
      |> Enum.reject(&get_in(&1, ["metadata", "deletionTimestamp"]))
      |> Enum.find_value(&unscheduled/1)
    else
      _ready_or_unread -> nil
    end
  end

  defp unscheduled(pod) do
    Enum.find_value(get_in(pod, ["status", "conditions"]) || [], fn
      %{"type" => "PodScheduled", "status" => "False", "reason" => "Unschedulable"} = condition ->
        condition["message"] || "no node has room for it."

      _condition ->
        nil
    end)
  end

  # A binding whose grants once succeeded logs in with its passwords: a Job that fails now, after
  # an upgrade of EHOS's image for instance, is kept with its logs, and the passwords with it. Its
  # TTL removes it in an hour, and the next pass runs it again.
  # One that ran out of its deadline may never have run (#892): its logs may be empty, and the
  # namespace's events say whether the scheduler placed its pod.
  defp kept(name, status) do
    why =
      if deadline_exceeded?(status),
        do:
          "did not finish within its deadline; its pod may never have been scheduled, as the " <>
            "namespace's events say",
        else: "failed; its logs say why"

    {:error, "GrantsFailed",
     "The grants Job #{name} #{why}. It runs again once its TTL removes it."}
  end

  defp deadline_exceeded?(status) do
    Enum.any?(
      status["conditions"] || [],
      &(&1["type"] == "Failed" and &1["status"] == "True" and &1["reason"] == "DeadlineExceeded")
    )
  end

  # A binding that never logged in: its Job ran out of its retries and its deadline, and a password
  # the operator cannot check is the one cause it can remove. The Job and the copies go, so the
  # next pass writes new passwords into both places and runs the Job again, at most once per Job's
  # life, ten minutes. Nothing uses these passwords yet.
  defp retried(conn, binding, name) do
    namespace = Binding.namespace(binding)

    with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "GrantsFailed"),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :owner),
             "GrantsFailed"
           ),
         :ok <-
           deleted(
             conn,
             "v1",
             "Secret",
             namespace,
             Binding.secret_name(binding, :app),
             "GrantsFailed"
           ) do
      {:error, "GrantsFailed",
       "The grants Job #{name} failed before this binding was ever granted. It runs again " <>
         "with new passwords."}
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

  # What it made in the environment's namespace goes; what holds data in ehos-data stays (D-54),
  # unless the spec asks it dropped, which it is first (D-100). A deployment whose names are not
  # ones the operator writes had nothing made for it.
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    result =
      with :ok <- sessions_ended(conn, resource),
           :ok <- reclaimed(conn, resource) do
        case removal(resource) do
          {:ok, workload, named} -> removed(conn, workload, named)
          :none -> :ok
        end
      end

    case result do
      :ok ->
        release(axn)

      # #652: the hold is written to the object as well as logged, so `kubectl describe` says what
      # the removal waits for. Written here: this pass's pipeline is
      # halted (`finalize/2`), so bonny's own status step does not run after it. A hold that has
      # not changed writes the same status, which makes no event.
      {:error, reason, message} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: #{message}")
        held = condition(axn, "Removed", "False", reason, message)
        written = put_in(resource["status"], held.status)

        case Kube.impl().apply_status(conn, written) do
          :ok ->
            held

          {:error, error} ->
            Logger.warning(
              "Writing #{resource["metadata"]["name"]}'s hold to its status: #{describe(error)}"
            )

            held
        end
    end
  end

  # D-100, D-101: an ephemeral environment's data, dropped before what reaches it goes. First the
  # workload stops (#642); then its entry in the apps Database, so CloudNativePG does not make the
  # schema again; then the schema, by the reclaim Job as its owner, in the environment's namespace,
  # which waits for this deployment to go (`Ehos.Operator.EnvironmentController`); then both roles,
  # which CloudNativePG drops once their objects go with `delete`; then their passwords in
  # ehos-data. Each step is skipped once done, so a pass that stopped is finished by the next, and
  # the finalizer is held until all are. The Job is skipped once both roles' objects are gone: they
  # go only after it succeeded, and it could not log in without their passwords. Only in an
  # environment that says it is ephemeral, and only a schema no other deployment names:
  # `ehos_<app>_<env>` writes `-` as `_`, so two bindings can name one schema.
  defp reclaimed(conn, resource) do
    with %Binding{reclaim: true} = binding <- valid_binding(resource),
         :reclaim <- production_kept(conn, binding),
         :ok <- schema_not_shared(conn, binding, resource),
         :ok <- each([:owner, :app], &role_made_to_reclaim(conn, binding, &1)),
         :ok <- grants_stopped(conn, binding),
         :ok <- stopped(conn, resource),
         {:ok, settings} <- settings(),
         :ok <- schema_entry_removed(conn, binding),
         :ok <- schema_dropped_unless_roles_gone(conn, binding, settings),
         :ok <- each([:owner, :app], &role_dropped(conn, binding, &1)) do
      each([:owner, :app], fn role ->
        deleted(conn, "v1", "Secret", @data, Binding.secret_name(binding, role), "NotReclaimed")
      end)
    else
      {:error, _reason, _message} = error -> error
      _nothing_to_drop -> :ok
    end
  end

  # D-116, #652: a binding's removal ends every session on it before anything else goes, and holds
  # while OpenBao does not answer. Each OpenBao role is removed first, so no credential is issued
  # on it any more, then every credential issued on it revoked: OpenBao ends their connections and
  # drops their roles, with the statements each lease carries, and tries again by itself when one
  # fails, as when it has lost its connection to the instance. A schema another deployment still
  # names keeps its sessions. An OpenBao that refuses the operator both, whose administrator has
  # not given it the operator's policy yet, holds no role the operator wrote.
  defp sessions_ended(conn, resource) do
    with %Binding{} = binding <- valid_binding(resource),
         true <- SessionStore.enabled?(),
         :ok <- schema_not_shared(conn, binding, resource),
         {:ok, session} <- openbao_session() do
      each([:read, :write], &sessions_revoked(session, Binding.session_role_name(binding, &1)))
    else
      {:error, "SchemaShared", _message} -> :ok
      {:error, "SessionsUnavailable", message} -> {:error, "SessionsNotEnded", message}
      {:error, _reason, _message} = error -> error
      _no_sessions -> :ok
    end
  end

  defp sessions_revoked(session, name) do
    deleted = SessionStore.delete_role(session, name)
    revoked = SessionStore.revoke(session, name)
    sessions_revoked_result(deleted, revoked, name)
  end

  defp sessions_revoked_result(:ok, :ok, _name), do: :ok
  defp sessions_revoked_result({:error, :refused}, {:error, :refused}, _name), do: :ok

  # Its credentials are revoked; the role stays, which a narrowed policy keeps the operator from
  # removing, and which the installation's administrator removes.
  defp sessions_revoked_result({:error, :refused}, :ok, name) do
    Logger.warning(
      "OpenBao refuses the operator to remove the role #{name}: its credentials are revoked, " <>
        "and the role stays until the installation's administrator removes it (D-159)."
    )

    :ok
  end

  defp sessions_revoked_result(_deleted, {:error, :refused}, name),
    do:
      {:error, "SessionsNotEnded",
       "OpenBao refuses the operator to revoke the credentials on #{name}. The installation's " <>
         "administrator gives OpenBao its policies, as #{@sessions_guide} says (D-159)."}

  defp sessions_revoked_result(_deleted, _revoked, name),
    do:
      {:error, "SessionsNotEnded",
       "OpenBao did not take the removal of #{name} or its credentials: the removal waits for it."}

  # #652: a grants Job still running holds CPU the reclaim Job needs, on a node that may have none
  # to spare, and only grants on a schema about to go: it is stopped first, its pod with it. Every
  # one of the binding's, not only the one this operator's settings name: one an earlier image or
  # pull credential started has another name. The reclaim Job carries the same labels, and stays.
  defp grants_stopped(conn, binding) do
    namespace = Binding.namespace(binding)

    case Kube.impl().list(conn, "batch/v1", "Job", namespace, Binding.labels(binding)) do
      {:ok, jobs} ->
        jobs
        |> Enum.map(&get_in(&1, ["metadata", "name"]))
        |> Enum.filter(&grants_job?(&1, binding))
        |> each(&deleted(conn, "batch/v1", "Job", namespace, &1, "NotReclaimed"))

      {:error, error} ->
        {:error, "NotReclaimed", "Listing the grants Jobs: #{describe(error)}"}
    end
  end

  defp grants_job?(name, binding),
    do:
      is_binary(name) and String.starts_with?(name, "ehos-grants-") and
        name != Binding.reclaim_job_name(binding)

  # The workload stops before its data goes (#642). A workload still running holds the CPU the
  # reclaim Job asks for, which on a node with none to spare it never gets, and it would write to a
  # schema being dropped. Its Deployment is scaled to none and waited for: deleted, it would leave
  # its ReplicaSets to the garbage collector, still able to make a pod meanwhile. Then nothing
  # further is done while a pod its selector matches is left, terminating or not; one that stays
  # terminating on a node that is gone holds the removal until someone force-deletes it, so the
  # message names it. The Deployment, and what else the workload had made, go after the data
  # (`removed/3`): the Job needs the owner's password and the network rule to the instance.
  defp stopped(conn, resource) do
    case removal(resource) do
      {:ok, workload, _named} -> workload_stopped(conn, workload)
      :none -> :ok
    end
  end

  # Every Deployment of the workload: the one named after it, and any its labels name, which an
  # earlier version of EHOS may have named otherwise. Each is scaled to none in the same pass.
  defp workload_stopped(conn, workload) do
    with {:ok, deployments} <- deployments_of(conn, workload) do
      held =
        deployments
        |> Enum.map(&scaled_to_none(conn, workload, &1))
        |> Enum.find(&(&1 != :ok))

      held || pods_gone(conn, workload, deployments)
    end
  end

  defp deployments_of(conn, workload) do
    namespace = Workload.namespace(workload)

    with {:ok, named} <- deployment(conn, workload),
         {:ok, labelled} <-
           Kube.impl().list(conn, "apps/v1", "Deployment", namespace, Workload.labels(workload)) do
      # Listed, a built-in kind carries no kind or apiVersion, which a patch needs.
      listed =
        Enum.map(labelled, &Map.merge(%{"apiVersion" => "apps/v1", "kind" => "Deployment"}, &1))

      {:ok, Enum.uniq_by(List.wrap(named) ++ listed, &get_in(&1, ["metadata", "name"]))}
    else
      {:error, reason} -> not_stopped(workload, "Deployment", reason)
    end
  end

  defp scaled_to_none(_conn, workload, %{"spec" => %{"replicas" => 0}} = current) do
    if scaled_down?(current),
      do: :ok,
      else: stopping(workload, "its replicas are going")
  end

  defp scaled_to_none(conn, workload, current) do
    case Kube.impl().merge(conn, current, %{"spec" => %{"replicas" => 0}}) do
      :ok -> stopping(workload, "it is scaled to none")
      {:error, reason} -> not_stopped(workload, "Deployment", reason)
    end
  end

  # The Deployment's controller has seen the change, and none of its replicas is left.
  defp scaled_down?(%{"metadata" => metadata} = current) do
    status = current["status"] || %{}

    (status["observedGeneration"] || 0) >= (metadata["generation"] || 0) and
      (status["replicas"] || 0) == 0
  end

  # A pod that has ended (evicted, refused by its node) runs nothing, and its ReplicaSet does not
  # delete it when scaled to none: only one that may still run holds the data.
  # By the workload's selector, and by each Deployment's own `matchLabels`, which one its labels
  # named may hold otherwise; its `matchExpressions` only narrow those, so what they leave out is
  # waited for too. One that selects by `matchExpressions` alone is not looked into: EHOS never
  # makes one, and only the operator may label a pod template as the application's. A Job's pod
  # (the reclaim Job's own, a grants Job) is never the workload's, so it never holds the stop.
  defp pods_gone(conn, workload, deployments) do
    namespace = Workload.namespace(workload)

    selectors =
      Enum.uniq([
        Workload.selector(workload)
        | for(
            deployment <- deployments,
            match = get_in(deployment, ["spec", "selector", "matchLabels"]),
            is_map(match) and match != %{},
            do: match
          )
      ])

    case pods_of(conn, namespace, selectors) do
      {:ok, pods} ->
        case Enum.reject(pods, &(ended?(&1) or of_a_job?(&1))) do
          [] -> :ok
          left -> stopping(workload, pods_left(left, namespace))
        end

      {:error, reason} ->
        not_stopped(workload, "Pod", reason)
    end
  end

  defp ended?(pod), do: get_in(pod, ["status", "phase"]) in ["Succeeded", "Failed"]

  defp of_a_job?(pod),
    do: Enum.any?(get_in(pod, ["metadata", "ownerReferences"]) || [], &(&1["kind"] == "Job"))

  defp pods_of(conn, namespace, selectors) do
    Enum.reduce_while(selectors, {:ok, []}, fn selector, {:ok, found} ->
      case Kube.impl().list(conn, "v1", "Pod", namespace, selector) do
        {:ok, pods} ->
          {:cont, {:ok, Enum.uniq_by(found ++ pods, &get_in(&1, ["metadata", "name"]))}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  @named_pods 5

  defp pods_left(pods, namespace) do
    names = Enum.map(pods, &get_in(&1, ["metadata", "name"]))
    more = length(names) - @named_pods
    listed = Enum.join(Enum.take(names, @named_pods), ", ")
    listed = if more > 0, do: "#{listed} and #{more} more", else: listed

    if Enum.any?(pods, &get_in(&1, ["metadata", "deletionTimestamp"])),
      do:
        "pods left: #{listed}; one that stays terminating because its node is gone may be " <>
          "force-deleted once the node is confirmed down (kubectl delete pod --force -n " <>
          "#{namespace})",
      else: "pods left: #{listed}"
  end

  defp stopping(workload, why),
    do:
      {:error, "Stopping",
       "The workload #{workload.application} is stopping before its data is dropped: #{why}."}

  defp not_stopped(workload, kind, reason),
    do:
      {:error, "NotReclaimed",
       "Stopping the workload #{workload.application} (#{kind}): #{describe(reason)}"}

  # Only an environment that says it is ephemeral has its data dropped: one that is production,
  # says nothing, or is not found keeps it, whatever the deployment's spec says.
  defp production_kept(conn, binding) do
    case ephemeral(conn, binding.environment) do
      :ephemeral ->
        :reclaim

      :not_ephemeral ->
        data_kept(binding, "an environment that is not ephemeral")

      :not_found ->
        data_kept(binding, "an environment that is not found")

      {:error, reason} ->
        {:error, "NotReclaimed", "EhosEnvironment #{binding.environment}: #{describe(reason)}"}
    end
  end

  # Whether the environment's object says it is ephemeral (D-98, D-100): what the operator asks
  # before it drops data or seeds, so that only an environment that says so is either.
  defp ephemeral(conn, environment) do
    case Kube.impl().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosEnvironment",
           Ehos.Cluster.namespace(),
           environment
         ) do
      {:ok, %{"spec" => %{"type" => "ephemeral"}}} -> :ephemeral
      {:ok, _not_ephemeral} -> :not_ephemeral
      {:error, :not_found} -> :not_found
      {:error, reason} -> {:error, reason}
    end
  end

  defp data_kept(binding, environment) do
    Logger.warning(
      "Deployment #{binding.application}-#{binding.environment} asks its data dropped in " <>
        "#{environment}: it is kept."
    )

    :kept
  end

  # Another deployment that names the same schema and is not being removed holds its data.
  defp schema_not_shared(conn, binding, %{"metadata" => %{"name" => own}}) do
    case Kube.impl().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Ehos.Cluster.schema_label() => binding.schema}
         ) do
      {:ok, deployments} ->
        if Enum.any?(deployments, &holds_schema?(&1, own)),
          do:
            {:error, "SchemaShared",
             "The schema #{binding.schema} is named by another deployment: it is kept."},
          else: :ok

      {:error, reason} ->
        {:error, "NotReclaimed", "Listing EhosDeployment: #{describe(reason)}"}
    end
  end

  defp holds_schema?(%{"metadata" => %{"name" => own}}, own), do: false

  defp holds_schema?(%{"metadata" => metadata}, _own),
    do: !Map.has_key?(metadata, "deletionTimestamp")

  # Before anything is changed, each role still there is this binding's, made to be dropped with
  # it: one made without the label is kept, as the admission policy would keep it anyway.
  defp role_made_to_reclaim(conn, binding, role) do
    {key, value} = Binding.reclaim_label()

    case role_found(conn, binding, role) do
      {:ok, nil} ->
        :ok

      {:ok, %{"metadata" => %{"labels" => %{^key => ^value} = labels}}} ->
        if Map.take(labels, Map.keys(Binding.labels(binding))) == Binding.labels(binding),
          do: :ok,
          else: role_kept(binding, role, "is another binding's")

      {:ok, _unlabelled} ->
        role_kept(binding, role, "was not made to be dropped")

      error ->
        error
    end
  end

  defp role_kept(binding, role, why),
    do:
      {:error, "RoleKept",
       "DatabaseRole #{Binding.role_object_name(binding, role)} #{why}: its data is kept."}

  defp schema_dropped_unless_roles_gone(conn, binding, settings) do
    with {:ok, owner} <- role_found(conn, binding, :owner),
         {:ok, app} <- role_found(conn, binding, :app) do
      if owner == nil and app == nil, do: :ok, else: schema_dropped(conn, binding, settings)
    end
  end

  defp role_found(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, object} -> {:ok, object}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "NotReclaimed", "DatabaseRole #{name}: #{describe(reason)}"}
    end
  end

  defp schema_dropped(conn, binding, settings) do
    namespace = Binding.namespace(binding)
    name = Binding.reclaim_job_name(binding)

    case Kube.impl().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> reclaim_started(conn, binding, settings, name)
      {:ok, job} -> reclaim_state(conn, job, namespace, name)
      {:error, reason} -> {:error, "NotReclaimed", "Job #{name}: #{describe(reason)}"}
    end
  end

  defp reclaim_started(conn, binding, settings, name) do
    # D-100: a reclaim runs only where the environment says it is ephemeral, and as its class.
    job = Binding.reclaim_job(%{binding | environment_type: :ephemeral}, settings)

    case Kube.impl().create(conn, job) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:error, "Reclaiming", "The reclaim Job #{name} is starting."}

      {:error, reason} ->
        {:error, "NotReclaimed", "Job #{name}: #{describe(reason)}"}
    end
  end

  defp reclaim_state(conn, job, namespace, name) do
    status = job["status"] || %{}

    cond do
      (status["succeeded"] || 0) > 0 ->
        :ok

      # Deleted, with its pod, so the next pass runs it again.
      failed?(status) ->
        with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "NotReclaimed"),
             do: {:error, "ReclaimFailed", "The reclaim Job #{name} failed; it runs again."}

      true ->
        running(conn, job, {"Reclaiming", "ReclaimUnschedulable", "reclaim"})
    end
  end

  defp schema_entry_removed(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.impl().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} -> entry_removed_from(conn, database, binding.schema, name)
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, "NotReclaimed", "Database #{name}: #{describe(reason)}"}
    end
  end

  defp entry_removed_from(conn, database, schema, name) do
    schemas = get_in(database, ["spec", "schemas"]) || []

    case Enum.reject(schemas, &(&1["name"] == schema)) do
      ^schemas ->
        :ok

      kept ->
        case Kube.impl().merge(conn, database, %{"spec" => %{"schemas" => kept}}) do
          :ok -> :ok
          {:error, reason} -> {:error, "NotReclaimed", "Database #{name}: #{describe(reason)}"}
        end
    end
  end

  # Done once CloudNativePG has dropped the role and let its object go, not when it is asked to.
  defp role_dropped(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case role_found(conn, binding, role) do
      {:ok, nil} ->
        :ok

      {:ok, %{"metadata" => %{"deletionTimestamp" => _}}} ->
        {:error, "Reclaiming", "CloudNativePG is dropping the role of DatabaseRole #{name}."}

      {:ok, object} ->
        with :ok <- reclaim_policy_delete(conn, object, name),
             :ok <-
               deleted(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name, "NotReclaimed"),
             do:
               {:error, "Reclaiming",
                "DatabaseRole #{name} is deleted; its role is dropped next."}

      error ->
        error
    end
  end

  defp reclaim_policy_delete(
         _conn,
         %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}},
         _name
       ),
       do: :ok

  defp reclaim_policy_delete(conn, object, name) do
    case Kube.impl().merge(conn, object, %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}}) do
      :ok -> :ok
      {:error, reason} -> {:error, "NotReclaimed", "DatabaseRole #{name}: #{describe(reason)}"}
    end
  end

  # What removing a deployment takes: everything its spec names, or, for one written before a field
  # its kind now requires, what its application and environment name, with its binding when it has
  # a valid one, and its entries by their labels.
  defp removal(resource) do
    case Workload.from_deployment(resource) do
      {:ok, workload} ->
        {:ok, workload, workload_names(workload) ++ binding_names(workload.binding)}

      {:error, _reason, _message} ->
        case Workload.names(resource) do
          {:ok, names} ->
            {:ok, names, application_names(names) ++ binding_names(valid_binding(resource))}

          :error ->
            :none
        end
    end
  end

  defp valid_binding(resource) do
    case Binding.from_deployment(resource) do
      {:ok, binding} -> binding
      _none -> nil
    end
  end

  # Found by the application's labels: a grants Job is named after the image that ran it, so one
  # an earlier version of EHOS made goes too, and so does anything a later version names otherwise.
  # And by the names it knows, whatever their labels: a workload, a password's copy or a network
  # rule someone relabelled would otherwise outlive the deployment, unless another application's
  # labels say it is that one's. The operator's settings are not needed, so a deployment still goes
  # when they fail.
  defp removed(conn, workload, named) do
    namespace = Workload.namespace(workload)
    labels = Workload.labels(workload)

    with :ok <- each(@made, fn {api, kind} -> removed_all(conn, api, kind, namespace, labels) end),
         :ok <- addresses_removed(conn, labels),
         :ok <- egress_removed(conn, labels, "NotRemoved") do
      each(named, fn
        {:entry, name} -> entry_removed(conn, workload, namespace, name)
        {api, kind, name} -> deleted(conn, api, kind, namespace, name, "NotRemoved")
      end)
    end
  end

  # D-117: the application's addresses in the environment, whichever environment of that name made
  # them, found by its labels in ehos-addresses.
  defp addresses_removed(conn, labels) do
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

  defp application_names(names) do
    [
      {"apps/v1", "Deployment", names.application},
      {"networking.k8s.io/v1", "NetworkPolicy", Workload.network_policy_name(names)},
      {"networking.k8s.io/v1", "NetworkPolicy", Workload.egress_policy_name(names)},
      {"v1", "Secret", Workload.secret_key_base_name(names)},
      {"v1", "Secret", Workload.sign_in_key_name(names)}
    ]
  end

  defp workload_names(workload) do
    application_names(workload) ++
      for serve <- workload.serves, do: {:entry, Workload.name(workload.application, serve)}
  end

  # An entry's Service, route and certificate, named as another application's may be: they go
  # unless that one's labels are on the Service or the route. Only what it found goes: a name found
  # free may be another application's by the time it is deleted. The certificate goes with the
  # Ingress, before it, and goes too where an earlier version's route was removed without it.
  defp entry_removed(conn, workload, namespace, name) do
    kinds = [{"networking.k8s.io/v1", "Ingress"}, {"v1", "Service"}]

    with {:ok, found} <- found(conn, kinds, namespace, name) do
      if Enum.all?(found, &unowned_or_ours?(&1, workload)),
        do: entry_objects_removed(conn, namespace, name, found),
        else: :ok
    end
  end

  defp entry_objects_removed(conn, namespace, name, found) do
    with :ok <- each(found, &entry_object_removed(conn, namespace, name, &1)),
         do: certificate_removed(conn, "Ingress", namespace, name, "NotRemoved")
  end

  defp unowned_or_ours?({_api, _kind, object}, workload),
    do: application_of(object) in [nil, workload.application]

  defp entry_object_removed(conn, namespace, name, {api, kind, _object}) do
    with :ok <- certificate_removed(conn, kind, namespace, name, "NotRemoved"),
         do: deleted(conn, api, kind, namespace, name, "NotRemoved")
  end

  defp found(conn, kinds, namespace, name) do
    Enum.reduce_while(kinds, {:ok, []}, fn {api, kind}, {:ok, found} ->
      case Kube.impl().get(conn, api, kind, namespace, name) do
        {:ok, object} ->
          {:cont, {:ok, [{api, kind, object} | found]}}

        {:error, :not_found} ->
          {:cont, {:ok, found}}

        {:error, reason} ->
          {:halt, {:error, "NotRemoved", "#{kind} #{name}: #{describe(reason)}"}}
      end
    end)
  end

  defp binding_names(nil), do: []

  defp binding_names(binding) do
    [
      {"networking.k8s.io/v1", "NetworkPolicy", Binding.network_policy_name(binding)},
      {"v1", "Secret", Binding.secret_name(binding, :owner)},
      {"v1", "Secret", Binding.secret_name(binding, :app)}
    ]
  end

  defp labelled_removed(conn, api_version, kind, namespace, %{"metadata" => %{"name" => name}}) do
    with :ok <- certificate_removed(conn, kind, namespace, name, "NotRemoved"),
         do: deleted(conn, api_version, kind, namespace, name, "NotRemoved")
  end

  defp removed_all(conn, api_version, kind, namespace, labels) do
    case Kube.impl().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} ->
        each(objects, &labelled_removed(conn, api_version, kind, namespace, &1))

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "NotRemoved", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end

  # Runs `fun` on each item in turn, stopping at the first that does not answer :ok.
  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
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

  defp condition(axn, type, status, reason, message) do
    condition = %{
      "type" => type,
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
    do: Axn.success_event(axn, reason: "Applied", message: "The deployment is applied.")

  defp announce(axn, _action, failure), do: Axn.failure_event(axn, failure)

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
