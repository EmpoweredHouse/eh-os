defmodule Ehos.Cluster.SecretStore do
  @moduledoc """
  OpenBao, where the values of the secrets people supply are kept (D-99), as the governance plane
  writes them and the operator reads them. Nothing else in EHOS names its address or these paths;
  the database sessions' are `Ehos.Cluster.SessionStore`'s, which logs in through `session/0`.

  Each caller logs in with the projected service-account token the chart mounts, for OpenBao's
  audience, as its own Kubernetes auth role: `ehos-governance` may write and delete and never read,
  `ehos-operator` may only read (D-99). A token lasts 15 minutes; one is asked for each operation,
  or each batch of deletions (`session/0`), rather than kept.

  Paths are relative to the KV v2 mount `ehos`:

    * `environments/<environment>/<application>/<name>` — an environment's value;
    * `templates/<template>/<application>/<name>` — a template's default for an application.

  A value is never logged and never put in an error: a failure says which step failed and the
  status OpenBao answered.

  A behaviour, so the tests of what writes and reads a value say what OpenBao answers
  (`Ehos.Cluster.SecretStoreMock`, D-160). The implementation is `Ehos.Cluster.SecretStoreImpl`,
  chosen at compile time with `config :ehos, Ehos.Cluster.SecretStore, impl: …`.
  """

  @typedoc "Where a value is kept, relative to the mount."
  @type path :: String.t()

  @typedoc "Why OpenBao could not be used: not configured, unreachable, or refusing."
  @type error :: {:error, :unavailable}

  @typedoc "A login, for several requests in a row."
  @type session :: Req.Request.t()

  @doc "Logs in once, for several requests in a row: a setting, or a batch of deletions."
  @callback session() :: {:ok, session()} | error()

  @doc "Writes `value` at `path` as a new version, in a session, and returns its number."
  @callback write(session(), path(), String.t()) :: {:ok, pos_integer()} | error()

  @doc "Reads the value at `path` in `version`, in a session, as the operator does."
  @callback read(session(), path(), pos_integer()) ::
              {:ok, String.t()} | {:error, :not_found} | error()

  @doc "Deletes `path` with every version it has, in a session. Deleting what is not there succeeds."
  @callback delete(session(), path()) :: :ok | error()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc "An environment's value of `name` for `application` (D-99)."
  @spec environment_path(String.t(), String.t(), String.t()) :: path()
  def environment_path(environment, application, name),
    do: Enum.join(["environments", environment, application, name], "/")

  # D-56's variables, libpq's, and those the release, the BEAM, the C library and Kubernetes read
  # or set in every container, which a secret given as `NAME` in upper case would collide with.
  @reserved_prefixes ~w(ehos_ database_ phx_ otel_ pg release_ erl_ elixir_ ld_ lc_ kubernetes_)
  @reserved_names ~w(secret_key_base path home hostname lang shell user tmpdir)

  @doc """
  Whether `name` is one a secret may have (D-99): a lowercase word that is not, once in upper case,
  one of the variables D-56 gives every workload, nor one PostgreSQL's client, the release, the
  BEAM, the C library or Kubernetes reads or sets in every container.
  """
  @spec name?(term()) :: boolean()
  def name?(name) when is_binary(name) do
    name =~ ~r/\A[a-z][a-z0-9_]{0,62}\z/ and name not in @reserved_names and
      not String.starts_with?(name, @reserved_prefixes)
  end

  def name?(_name), do: false

  @doc "Why a name is refused, for a person."
  @spec name_rule() :: String.t()
  def name_rule do
    "a lowercase word of at most 63 letters, digits and underscores, starting with a letter, " <>
      "and not one EHOS or the runtime gives every workload (ehos_*, database_*, phx_*, otel_*, " <>
      "pg*, release_*, erl_*, elixir_*, ld_*, lc_*, kubernetes_*, secret_key_base, path, home, " <>
      "hostname, lang, shell, user, tmpdir)"
  end

  @doc """
  Whether `path` is `application`'s own value of `name`: in `environment`, or as a template's
  default (D-99). The operator reads no other path for a deployment.
  """
  @spec own_path?(term(), String.t(), String.t(), String.t()) :: boolean()
  def own_path?(path, application, environment, name) when is_binary(path) do
    case String.split(path, "/") do
      ["environments", ^environment, ^application, ^name] -> true
      ["templates", template, ^application, ^name] -> template =~ ~r/\A[a-z0-9][-a-z0-9]{0,62}\z/
      _other -> false
    end
  end

  def own_path?(_path, _application, _environment, _name), do: false

  @doc "What every path of the environment named `environment` begins with."
  @spec environment_prefix(String.t()) :: String.t()
  def environment_prefix(environment), do: Enum.join(["environments", environment, ""], "/")

  @doc "A template's default value of `name` for `application` (D-99)."
  @spec template_path(String.t(), String.t(), String.t()) :: path()
  def template_path(template, application, name),
    do: Enum.join(["templates", template, application, name], "/")

  @doc """
  Writes `value` at `path` as a new version and returns its number, in a session of its own.
  OpenBao keeps the earlier versions (D-99).
  """
  @spec write(path(), String.t()) :: {:ok, pos_integer()} | error()
  def write(path, value) when is_binary(path) and is_binary(value) do
    with {:ok, session} <- current().session(), do: current().write(session, path, value)
  end

  @doc "Reads the value at `path` in `version`, in a session of its own."
  @spec read(path(), pos_integer()) :: {:ok, String.t()} | {:error, :not_found} | error()
  def read(path, version) when is_binary(path) and is_integer(version) and version > 0 do
    with {:ok, session} <- current().session(), do: current().read(session, path, version)
  end

  @doc "Deletes `path` with every version it has, in a session of its own."
  @spec delete(path()) :: :ok | error()
  def delete(path) when is_binary(path) do
    with {:ok, session} <- current().session(), do: current().delete(session, path)
  end
end

defmodule Ehos.Cluster.SecretStoreImpl do
  @moduledoc """
  OpenBao over HTTP, at the address, role and token file `Ehos.Cluster.SecretStoreSettings`
  names. A request is bounded: two seconds to connect, five to answer, no retry.

  `session/1` takes, for a test, `plug:`, Req.Test's stand-in for OpenBao, and `hostname:`, the
  name to verify OpenBao's certificate against when it is reached through a port forward. Neither
  lifts a bound.
  """

  @behaviour Ehos.Cluster.SecretStore

  require Logger

  alias Ehos.Cluster.SecretStoreSettings

  @mount "ehos"
  @connect_timeout 2_000
  # Short: a write is made while the decision's transaction holds its row.
  @receive_timeout 5_000

  @impl true
  def write(%Req.Request{} = session, path, value) when is_binary(path) and is_binary(value) do
    case Req.post(session, url: "/#{@mount}/data/#{path}", json: %{data: %{value: value}}) do
      {:ok, %Req.Response{status: 200, body: %{"data" => %{"version" => version}}}}
      when is_integer(version) and version > 0 ->
        {:ok, version}

      other ->
        failed("write", other)
    end
  end

  @impl true
  def read(%Req.Request{} = session, path, version)
      when is_binary(path) and is_integer(version) and version > 0 do
    case Req.get(session, url: "/#{@mount}/data/#{path}", params: [version: version]) do
      {:ok, %Req.Response{status: 200, body: %{"data" => %{"data" => %{"value" => value}}}}}
      when is_binary(value) ->
        {:ok, value}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :not_found}

      other ->
        failed("read", other)
    end
  end

  @impl true
  def delete(%Req.Request{} = session, path) when is_binary(path) do
    case Req.delete(session, url: "/#{@mount}/metadata/#{path}") do
      {:ok, %Req.Response{status: status}} when status in [200, 204, 404] -> :ok
      other -> failed("delete", other)
    end
  end

  @doc """
  Logs in, as `c:Ehos.Cluster.SecretStore.session/0` does; `opts` take `plug:` and `hostname:`,
  for a test, and nothing else.
  """
  @impl true
  @spec session(keyword()) :: {:ok, Ehos.Cluster.SecretStore.session()} | {:error, :unavailable}
  def session(opts \\ []) do
    opts = Keyword.validate!(opts, [:plug, :hostname])
    logged_in(SecretStoreSettings.current().openbao(), opts)
  end

  # The token's path is the chart's, from the configuration, never a caller's.
  # sobelow_skip ["Traversal.FileModule"]
  defp logged_in(config, opts) do
    with %{url: url} <- config,
         {:ok, jwt} <- File.read(config.token_file),
         request = base(url, config.ca_file, opts),
         {:ok, %Req.Response{status: 200, body: %{"auth" => %{"client_token" => token}}}}
         when is_binary(token) <-
           Req.post(request,
             url: "/auth/kubernetes/login",
             json: %{role: config.role, jwt: String.trim(jwt)}
           ) do
      {:ok, Req.Request.put_header(request, "x-vault-token", token)}
    else
      nil -> {:error, :unavailable}
      {:error, reason} when is_atom(reason) -> failed("login", {:error, reason})
      other -> failed("login", other)
    end
  end

  # A test's options first, the bounds after them, so none is lifted.
  defp base(url, ca_file, opts) do
    tls = if ca_file, do: [transport_opts: [cacertfile: ca_file]], else: []
    hostname = if opts[:hostname], do: [hostname: opts[:hostname]], else: []
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []

    Req.new(
      plug ++
        [
          base_url: url <> "/v1",
          connect_options: hostname ++ tls ++ [timeout: @connect_timeout],
          receive_timeout: @receive_timeout,
          retry: false,
          # A redirect to another host would send the login's token, or x-vault-token, there (#1334).
          redirect: false
        ]
    )
  end

  @doc """
  Logs that `step` failed with `result`, a request's, and returns `{:error, :unavailable}`.
  `Ehos.Cluster.SessionStoreImpl` reports through it too.
  """
  @spec unavailable(String.t(), term()) :: {:error, :unavailable}
  def unavailable(step, result), do: failed(step, result)

  # Only the step and OpenBao's status, or the transport's reason: a body may echo what was sent,
  # and another exception's message may hold it, as an encoding error holds the text it refused.
  defp failed(step, result) do
    why =
      case result do
        {:ok, %Req.Response{status: status}} -> "answered #{status}"
        {:error, %Req.TransportError{reason: reason}} -> inspect(reason)
        {:error, %{__exception__: true, __struct__: module}} -> inspect(module)
        {:error, reason} when is_atom(reason) -> inspect(reason)
        {:error, _reason} -> "failed"
      end

    Logger.warning("OpenBao: #{step} failed: #{why}")
    {:error, :unavailable}
  end
end
