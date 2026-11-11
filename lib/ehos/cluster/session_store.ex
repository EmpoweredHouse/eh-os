defmodule Ehos.Cluster.SessionStore do
  @moduledoc """
  OpenBao's side of a person's database session (D-116, D-167), as the operator writes it: the
  managing role's password kept for each instance, the connection to each instance, the two roles
  per binding a credential is issued on, and their removal. It logs in as `Ehos.Cluster.SecretStore`
  does, whose session it takes, and nothing else in EHOS names these paths:

    * `ehos-operator/data/instances/<instance>/sessions` — the managing role's password, kept by the
      operator before it makes the role, in a KV version 2 mount of its own (D-167);
    * `database/config/<instance>` — OpenBao's connection to the instance, as `ehos_sessions`;
    * `database/roles/<role>` — a binding's `<schema>_read` and `<schema>_write`;
    * `sys/leases/revoke-prefix/database/creds/<role>` — every credential issued on a role.

  A 403 is `:refused`: OpenBao does not let the operator there, as on an installation whose
  administrator has not yet given OpenBao the operator's policy (D-167). A password is never logged
  and never put in an error: a failure says which step failed and the status OpenBao answered.

  A behaviour, so the tests of the operator say what OpenBao answers
  (`Ehos.Cluster.SessionStoreMock`). The implementation is `Ehos.Cluster.SessionStoreImpl`,
  chosen at compile time with `config :ehos, Ehos.Cluster.SessionStore, impl: …`.
  """

  alias Ehos.Cluster.{SecretStore, SecretStoreSettings}

  @typedoc "Why OpenBao could not be used: not configured, unreachable, or refusing."
  @type error :: {:error, :unavailable}

  @doc """
  Keeps `password` as `instance`'s managing role's, unless a password is kept already, and returns
  the one kept (D-167). Of the passes that try, the first one's is kept, and each answers the
  password that was.
  """
  @callback keep_password(SecretStore.session(), instance :: String.t(), password :: String.t()) ::
              {:ok, String.t()} | {:error, :refused} | error()

  @doc "The managing role's password kept for `instance`, or `:not_found` when none is (D-167)."
  @callback kept_password(SecretStore.session(), instance :: String.t()) ::
              {:ok, String.t()} | {:error, :not_found | :refused} | error()

  @doc "Whether OpenBao holds a connection to `instance`."
  @callback connected?(SecretStore.session(), instance :: String.t()) ::
              {:ok, boolean()} | {:error, :refused} | error()

  @doc """
  Writes OpenBao's connection to `instance`, which OpenBao verifies by connecting with it
  (`Ehos.Operator.Binding.sessions_connection/2` builds `settings`). One OpenBao cannot connect
  with, a wrong password among them, is `:not_connected`.
  """
  @callback connect(SecretStore.session(), instance :: String.t(), settings :: map()) ::
              :ok | {:error, :not_connected | :refused} | error()

  @doc "Writes the OpenBao role `name` a credential is issued on (`Binding.session_role/3`)."
  @callback put_role(SecretStore.session(), name :: String.t(), role :: map()) ::
              :ok | {:error, :refused} | error()

  @doc """
  Has OpenBao revoke every credential issued on the role `name`. It returns once OpenBao has taken
  them, not once each is done: OpenBao ends their connections, drops their roles and retries a
  failure by itself.
  """
  @callback revoke(SecretStore.session(), name :: String.t()) ::
              :ok | {:error, :refused} | error()

  @doc "Removes the role `name`. Removing one that is not there succeeds."
  @callback delete_role(SecretStore.session(), name :: String.t()) ::
              :ok | {:error, :refused} | error()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc "Whether the installation runs OpenBao: without it, no session is offered."
  @spec enabled?() :: boolean()
  def enabled?, do: SecretStoreSettings.current().openbao() != nil
end

defmodule Ehos.Cluster.SessionStoreImpl do
  @moduledoc """
  OpenBao's database engine and the operator's KV mount over HTTP, in a session of
  `Ehos.Cluster.SecretStoreImpl`'s, whose bounds every request keeps.
  """

  @behaviour Ehos.Cluster.SessionStore

  require Logger

  alias Ehos.Cluster.SecretStoreImpl

  @kept "ehos-operator"

  # OpenBao writes it only when nothing is at the path (check-and-set 0), and the operator may only
  # create there, so a refused write is another pass's that came first: each reads back what was.
  @impl true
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
      {:error, :not_found} -> refused_or_unavailable("keeping a password", result)
      kept -> kept
    end
  end

  @impl true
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

  # Its settings hold no password.
  @impl true
  def connected?(%Req.Request{} = session, instance) when is_binary(instance) do
    case Req.get(session, url: "/database/config/#{instance}") do
      {:ok, %Req.Response{status: 200}} -> {:ok, true}
      {:ok, %Req.Response{status: 404}} -> {:ok, false}
      other -> refused_or_unavailable("reading a connection", other)
    end
  end

  # OpenBao answers 400 to a connection it cannot make.
  @impl true
  def connect(%Req.Request{} = session, instance, settings)
      when is_binary(instance) and is_map(settings) do
    case Req.post(session, url: "/database/config/#{instance}", json: settings) do
      {:ok, %Req.Response{status: status}} when status in [200, 204] ->
        :ok

      {:ok, %Req.Response{status: 400}} = result ->
        _unavailable = SecretStoreImpl.unavailable("writing a connection", result)
        {:error, :not_connected}

      other ->
        refused_or_unavailable("writing a connection", other)
    end
  end

  @impl true
  def put_role(%Req.Request{} = session, name, role) when is_binary(name) and is_map(role) do
    case Req.post(session, url: "/database/roles/#{name}", json: role) do
      {:ok, %Req.Response{status: status}} when status in [200, 204] -> :ok
      other -> refused_or_unavailable("writing a role", other)
    end
  end

  # Not synchronous: an operator's pass cannot wait for connections to end (bonny gives a periodic
  # pass 5 seconds). OpenBao answers 202 to it. The prefix has no trailing slash: OpenBao refuses a
  # write to a path ending in one, and adds it to the prefix itself, so no other role's credentials
  # match. A 400's reasons are logged: the request carries no secret, and without sync OpenBao only
  # marks each lease to end, so they come from the path, or from scanning and storing leases, and
  # name lease IDs, never a credential.
  @impl true
  def revoke(%Req.Request{} = session, name) when is_binary(name) do
    case Req.post(session,
           url: "/sys/leases/revoke-prefix/database/creds/#{name}",
           json: %{sync: false}
         ) do
      {:ok, %Req.Response{status: status}} when status in [200, 202, 204] ->
        :ok

      {:ok, %Req.Response{status: 400, body: %{"errors" => [_ | _] = errors}}} ->
        Logger.warning(
          "OpenBao: revoking a role's credentials (#{name}) failed: #{Enum.join(errors, "; ")}"
        )

        {:error, :unavailable}

      other ->
        refused_or_unavailable("revoking a role's credentials", other)
    end
  end

  @impl true
  def delete_role(%Req.Request{} = session, name) when is_binary(name) do
    case Req.delete(session, url: "/database/roles/#{name}") do
      {:ok, %Req.Response{status: status}} when status in [200, 204, 404] -> :ok
      other -> refused_or_unavailable("removing a role", other)
    end
  end

  defp kept_path(instance), do: "instances/#{instance}/sessions"

  defp refused_or_unavailable(step, {:ok, %Req.Response{status: 403}} = result) do
    _unavailable = SecretStoreImpl.unavailable(step, result)
    {:error, :refused}
  end

  defp refused_or_unavailable(step, result), do: SecretStoreImpl.unavailable(step, result)
end
