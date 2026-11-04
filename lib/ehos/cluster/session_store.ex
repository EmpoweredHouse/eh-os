defmodule Ehos.Cluster.SessionStore do
  @moduledoc """
  OpenBao's side of a person's database session (D-116, D-159), as the operator writes it: the
  managing role's password kept for each instance, the connection to each instance, the two roles
  per binding a credential is issued on, and their removal. It logs in as `Ehos.Cluster.SecretStore`
  does, whose session it takes, and nothing else in EHOS names these paths:

    * `ehos-operator/data/instances/<instance>/sessions` — the managing role's password, kept by the
      operator before it makes the role, in a KV version 2 mount of its own (D-159);
    * `database/config/<instance>` — OpenBao's connection to the instance, as `ehos_sessions`;
    * `database/roles/<role>` — a binding's `<schema>_read` and `<schema>_write`;
    * `sys/leases/revoke-prefix/database/creds/<role>/` — every credential issued on a role.

  A 403 is `:refused`: OpenBao does not let the operator there, as on an installation whose
  administrator has not yet given OpenBao the operator's policy (D-159). A password is never logged
  and never put in an error: a failure says which step failed and the status OpenBao answered.
  """

  alias Ehos.Cluster.SecretStore

  @kept "ehos-operator"
  # OpenBao connects to the instance before it answers a connection's write (its own timeout is
  # 5 s), and a revocation with sync waits for each credential's connections to end, up to 10 s
  # each: longer than SecretStore's 5 s, sized for a write made while a transaction holds a row.
  @instance_timeout 60_000

  @typedoc "Why OpenBao could not be used: not configured, unreachable, or refusing."
  @type error :: {:error, :unavailable}

  @doc "Whether the installation runs OpenBao: without it, no session is offered."
  @spec enabled?() :: boolean()
  def enabled?, do: SecretStore.enabled?()

  @doc """
  Keeps `password` as `instance`'s managing role's, unless a password is kept already, and returns
  the one kept (D-159). OpenBao writes it only when nothing is at the path (check-and-set 0), and
  the operator may only create there, so of the passes that try, the first one's is kept, and each
  reads back what was: a refused write is another pass's that came first.
  """
  @spec keep_password(SecretStore.session(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, :refused} | error()
  def keep_password(%Req.Request{} = session, instance, password)
      when is_binary(instance) and is_binary(password) do
    case kept_password(session, instance) do
      {:error, :not_found} -> written_once(session, instance, password)
      kept -> kept
    end
  end

  defp written_once(session, instance, password) do
    body = %{options: %{cas: 0}, data: %{password: password}}
    result = Req.post(session, url: "/#{@kept}/data/#{kept_path(instance)}", json: body)

    case kept_password(session, instance) do
      {:error, :not_found} -> SecretStore.unavailable("keeping a password", result)
      kept -> kept
    end
  end

  @doc "The managing role's password kept for `instance`, or `:not_found` when none is (D-159)."
  @spec kept_password(SecretStore.session(), String.t()) ::
          {:ok, String.t()} | {:error, :not_found | :refused} | error()
  def kept_password(%Req.Request{} = session, instance) when is_binary(instance) do
    case Req.get(session, url: "/#{@kept}/data/#{kept_path(instance)}") do
      {:ok, %Req.Response{status: 200, body: %{"data" => %{"data" => %{"password" => password}}}}}
      when is_binary(password) and password != "" ->
        {:ok, password}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :not_found}

      other ->
        refused_or_unavailable("reading a kept password", other)
    end
  end

  @doc "Whether OpenBao holds a connection to `instance`. Its settings hold no password."
  @spec connected?(SecretStore.session(), String.t()) ::
          {:ok, boolean()} | {:error, :refused} | error()
  def connected?(%Req.Request{} = session, instance) when is_binary(instance) do
    case Req.get(session, url: "/database/config/#{instance}") do
      {:ok, %Req.Response{status: 200}} -> {:ok, true}
      {:ok, %Req.Response{status: 404}} -> {:ok, false}
      other -> refused_or_unavailable("reading a connection", other)
    end
  end

  @doc """
  Writes OpenBao's connection to `instance`, which OpenBao verifies by connecting with it
  (`Ehos.Operator.Binding.sessions_connection/2` builds `settings`). OpenBao refuses one it cannot
  connect with, a wrong password among them, with 400: `:not_connected`.
  """
  @spec connect(SecretStore.session(), String.t(), map()) ::
          :ok | {:error, :not_connected | :refused} | error()
  def connect(%Req.Request{} = session, instance, settings)
      when is_binary(instance) and is_map(settings) do
    case Req.post(session,
           url: "/database/config/#{instance}",
           json: settings,
           receive_timeout: @instance_timeout
         ) do
      {:ok, %Req.Response{status: status}} when status in [200, 204] ->
        :ok

      {:ok, %Req.Response{status: 400}} = result ->
        SecretStore.unavailable("writing a connection", result)
        {:error, :not_connected}

      other ->
        refused_or_unavailable("writing a connection", other)
    end
  end

  @doc "Writes the OpenBao role `name` a credential is issued on (`Binding.session_role/3`)."
  @spec put_role(SecretStore.session(), String.t(), map()) :: :ok | {:error, :refused} | error()
  def put_role(%Req.Request{} = session, name, role) when is_binary(name) and is_map(role) do
    case Req.post(session, url: "/database/roles/#{name}", json: role) do
      {:ok, %Req.Response{status: status}} when status in [200, 204] -> :ok
      other -> refused_or_unavailable("writing a role", other)
    end
  end

  @doc """
  Revokes every credential issued on the role `name`, and returns once OpenBao has: their
  connections ended and their roles dropped on the instance.
  """
  @spec revoke(SecretStore.session(), String.t()) :: :ok | {:error, :refused} | error()
  def revoke(%Req.Request{} = session, name) when is_binary(name) do
    case Req.post(session,
           url: "/sys/leases/revoke-prefix/database/creds/#{name}/",
           json: %{sync: true},
           receive_timeout: @instance_timeout
         ) do
      {:ok, %Req.Response{status: status}} when status in [200, 204] -> :ok
      other -> refused_or_unavailable("revoking a role's credentials", other)
    end
  end

  @doc "Removes the role `name`. Removing one that is not there succeeds."
  @spec delete_role(SecretStore.session(), String.t()) :: :ok | {:error, :refused} | error()
  def delete_role(%Req.Request{} = session, name) when is_binary(name) do
    case Req.delete(session, url: "/database/roles/#{name}") do
      {:ok, %Req.Response{status: status}} when status in [200, 204, 404] -> :ok
      other -> refused_or_unavailable("removing a role", other)
    end
  end

  defp kept_path(instance), do: "instances/#{instance}/sessions"

  defp refused_or_unavailable(step, {:ok, %Req.Response{status: 403}} = result) do
    SecretStore.unavailable(step, result)
    {:error, :refused}
  end

  defp refused_or_unavailable(step, result), do: SecretStore.unavailable(step, result)
end
