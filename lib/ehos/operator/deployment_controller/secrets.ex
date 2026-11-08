defmodule Ehos.Operator.DeploymentController.Secrets do
  @moduledoc """
  The Secrets a deployment's workload runs with: its secrets read from OpenBao (D-99),
  `SECRET_KEY_BASE` (D-56), and its client key (D-64, D-68, D-69, D-81), whose public half
  `Ehos.Operator.DeploymentController` reports as `clientKey`.
  """

  import Ehos.Operator.DeploymentController.Objects, only: [deleted: 6, each: 2, describe: 1]

  require Logger

  alias Bonny.Axn
  alias Ehos.Cluster.SecretStore
  alias Ehos.Operator.DeploymentController.Objects
  alias Ehos.Operator.{Kube, Workload}

  @doc """
  Writes the Secret of `workload`'s secrets, once.

  D-99: the secrets the deployment resolved, read from OpenBao with the operator's own role and
  written once, immutable, under a name their versions make; a pass that finds it reads nothing.
  With OpenBao down, the workload keeps the Secret it runs with, and this pass waits (FM-29).
  """
  @spec secrets_written(K8s.Conn.t(), Workload.t()) :: Objects.result()
  def secrets_written(_conn, %Workload{secrets: []}), do: :ok

  def secrets_written(conn, workload) do
    name = Workload.secrets_name(workload)

    case Kube.current().get(conn, "v1", "Secret", Workload.namespace(workload), name) do
      {:ok, _secret} ->
        :ok

      {:error, :not_found} ->
        new_secrets(conn, workload)

      {:error, reason} ->
        {:error, "SecretsNotWritten", describe(reason)}
    end
  end

  defp new_secrets(conn, workload) do
    with {:ok, values} <- secret_values(workload), do: secrets_created(conn, workload, values)
  end

  defp secrets_created(conn, workload, values) do
    case Kube.current().create(conn, Workload.secrets(workload, values)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "SecretsNotWritten", describe(reason)}
    end
  end

  # Each value in one login; never in a message, which names the secret and its version alone.
  defp secret_values(workload) do
    case SecretStore.current().session() do
      {:ok, session} ->
        Enum.reduce_while(workload.secrets, {:ok, %{}}, &secret_read(session, &1, &2))

      {:error, :unavailable} ->
        secrets_unavailable()
    end
  end

  defp secret_read(session, secret, {:ok, values}) do
    case SecretStore.current().read(session, secret.path, secret.version) do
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

  @doc """
  Removes the Secrets of the secrets `workload` no longer names, once `resource`'s spec is the one
  last available.

  D-99: once the workload has rolled, its spec the one last available, the Secrets of its secrets
  it no longer names; until then, pods of the rollout under way, or of the one before it, may
  still start with them.
  """
  @spec secrets_pruned(K8s.Conn.t(), map(), Workload.t()) :: Objects.result()
  def secrets_pruned(conn, %{"spec" => spec} = resource, workload) do
    if get_in(resource, ["status", "lastAvailable"]) == spec,
      do: secrets_pruned_but(conn, workload, Workload.secrets_name(workload)),
      else: :ok
  end

  defp secrets_pruned_but(conn, workload, keep) do
    namespace = Workload.namespace(workload)

    case Kube.current().list(conn, "v1", "Secret", namespace, Workload.secrets_selector(workload)) do
      {:ok, secrets} ->
        secrets
        |> Enum.map(& &1["metadata"]["name"])
        |> Enum.reject(&(&1 == keep))
        |> each(&deleted(conn, "v1", "Secret", namespace, &1, "SecretsNotPruned"))

      {:error, reason} ->
        {:error, "SecretsNotPruned", describe(reason)}
    end
  end

  @doc """
  Writes `workload`'s `SECRET_KEY_BASE` Secret, once.

  D-56: made once, and never rewritten, so a restart keeps the sessions it signed. A pass that
  finds it reads it, rather than asking to write a new key the API server would refuse.
  """
  @spec secret_key_base(K8s.Conn.t(), Workload.t()) :: Objects.result()
  def secret_key_base(conn, workload) do
    name = Workload.secret_key_base_name(workload)

    case Kube.current().get(conn, "v1", "Secret", Workload.namespace(workload), name) do
      {:ok, _secret} ->
        :ok

      {:error, :not_found} ->
        secret_key_base_created(conn, workload)

      {:error, reason} ->
        {:error, "SecretNotWritten", describe(reason)}
    end
  end

  defp secret_key_base_created(conn, workload) do
    case Kube.current().create(conn, Workload.secret_key_base(workload)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "SecretNotWritten", describe(reason)}
    end
  end

  @doc """
  Answers the public half of `workload`'s client key, and writes the key once if it is missing;
  for a workload that is not a client, nil.

  D-64, D-68, D-69, D-81: a workload that signs people in or reads the people has a client key,
  made once like SECRET_KEY_BASE and never rewritten, so a redeploy keeps the client's key; its
  public half is what the pass reports. One that does neither has no key reported, and any key
  it had is left until the deployment goes. A Secret that is not D-68's key is reported, never
  replaced.
  """
  @spec sign_in_key(K8s.Conn.t(), Workload.t()) :: {:ok, map() | nil} | Objects.error()
  def sign_in_key(conn, workload) do
    if Workload.client?(workload),
      do: kept_sign_in_key(conn, workload),
      else: {:ok, nil}
  end

  defp kept_sign_in_key(conn, workload) do
    name = Workload.sign_in_key_name(workload)
    namespace = Workload.namespace(workload)

    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, secret} -> secret |> stored_key() |> public_key()
      {:error, :not_found} -> new_sign_in_key(conn, workload, namespace, name)
      {:error, reason} -> {:error, "SignInKeyNotRead", describe(reason)}
    end
  end

  # The key made here is the one reported; when another pass made one first, that one, read back.
  defp new_sign_in_key(conn, workload, namespace, name) do
    secret = Workload.sign_in_key(workload)

    case Kube.current().create(conn, secret) do
      :ok ->
        public_key(secret["stringData"][Workload.sign_in_key_file()])

      {:error, :already_exists} ->
        sign_in_key_read_back(conn, namespace, name)

      {:error, reason} ->
        {:error, "SignInKeyNotWritten", describe(reason)}
    end
  end

  defp sign_in_key_read_back(conn, namespace, name) do
    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, secret} -> secret |> stored_key() |> public_key()
      {:error, reason} -> {:error, "SignInKeyNotRead", describe(reason)}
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

  @doc """
  Names the client key's `kid` on the pods of `deployment`, a `Deployment`'s manifest.

  D-68: the pods name the key they were started with, so a key made again, after its Secret was
  deleted, rolls them out: a running pod keeps the file it mounted, and the kubelet stops
  watching an immutable Secret.
  """
  @spec client_key_kid(map(), map() | nil) :: map()
  def client_key_kid(deployment, nil), do: deployment

  def client_key_kid(deployment, %{"kid" => kid}) do
    deployment
    |> update_in(["spec", "template", "metadata"], &Map.put_new(&1, "annotations", %{}))
    |> put_in(
      ["spec", "template", "metadata", "annotations", "ehos.empowered.house/client-key"],
      kid
    )
  end

  @doc """
  Reports the client key's public half in the status, or removes it for nil.

  D-68: the public JWK the governance plane reads, or none for a workload that signs nobody in.
  A key that changes is said so: it is replaced only by deleting its Secret.
  """
  @spec client_key(Axn.t(), map() | nil) :: Axn.t()
  def client_key(axn, nil),
    do: Axn.update_status(axn, &Map.delete(&1, "clientKey"))

  def client_key(%Axn{resource: resource} = axn, %{"kid" => new} = public) do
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
end
