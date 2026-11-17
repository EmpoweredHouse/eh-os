defmodule Ehos.Operator.Provision do
  @moduledoc """
  Makes a binding's roles and schema on a PostgreSQL database outside the installation (D-170),
  from the provisioning Job in `ehos-data` that `Ehos.Operator.ProvisionJob` makes, connected as
  the managing role. The operator connects to no database and reads no Secret there: the Job
  mounts the managing role's Secret and the two roles' passwords the operator wrote.

  In one transaction, after `createrole_self_grant` is set empty on it so the managing role
  inherits no role it makes:

    1. the claim: a role of the binding's four names that is there must be one the managing role
       made for this application in this environment, which its comment says
       (`Ehos.Operator.Binding.comment/2`), and the schema, when it is there, must be owned by the
       binding's owner role;
    2. the owner and the runtime roles, which log in with their connection limits and their
       passwords, each sent as the SCRAM-SHA-256 verifier this module computes, never in clear;
    3. the schema's two group roles, which do not log in (D-171);
    4. the schema, owned by the owner role: the managing role, which holds `ADMIN OPTION` on the
       owner role and may not act as it, is granted `SET` on it for the statement and has it
       taken back after;
    5. when the chart names an `administratorRole`, each group granted to it
       `WITH ADMIN TRUE, INHERIT FALSE, SET FALSE`.

  A role it makes carries the binding's comment, which it writes only when it makes the role. Every
  name goes into a statement quoted as an identifier, and the database's name into none. A
  provisioning that stops at any statement leaves nothing, a membership of the managing role's
  included.

  It prints the result as one line of JSON after `marker/0`, which the operator reads from the
  pod's log: `provisioned`, or why not, as the reason a deployment waits for. It raises only when
  its variables are not ones `Ehos.Operator.ProvisionJob` sets.

      $ bin/ehos eval "Ehos.Operator.Provision.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` and
  `PGSSLROOTCERT`, and `EHOS_APPLICATION`, `EHOS_ENVIRONMENT`, `EHOS_OWNER_PASSWORD`,
  `EHOS_RUNTIME_PASSWORD`, `EHOS_OWNER_CONNECTION_LIMIT`, `EHOS_RUNTIME_CONNECTION_LIMIT` and
  `EHOS_ADMINISTRATOR_ROLE`, through `Ehos.Operator.JobEnvironment`.
  """

  alias Ehos.Operator.{Binding, JobEnvironment, ResourceCheck}

  @marker "ehos-provision "
  @environment_pattern ~r/\A[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?\z/
  # The passwords the operator makes (Binding.new_password/0).
  @password_pattern ~r/\A[A-Za-z0-9_-]{43}\z/
  # PostgreSQL's own default (scram_iterations).
  @iterations 4_096

  @typedoc "What the Job is asked to make, from its variables."
  @type request :: %{
          binding: Binding.t(),
          passwords: %{Binding.role() => String.t()},
          limits: %{Binding.role() => pos_integer()},
          administrator: String.t() | nil
        }

  @typedoc "A query: a statement and its parameters, answered with the rows."
  @type query :: (String.t(), [term()] -> [[term()]])

  @typedoc "The Job's result: `provisioned`, or the reason and the message of why not."
  @type result :: %{required(String.t()) => String.t() | boolean()}

  @doc "What starts the line of the log that holds the result."
  @spec marker() :: String.t()
  def marker, do: @marker

  @doc "Provisions from the Job's variables and prints the result."
  @spec run() :: :ok
  def run do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    env = JobEnvironment.current().variables()
    request = request(env)
    env |> provision(request) |> printed() |> IO.puts()
    :ok
  end

  @doc "The line of the log that holds `result`, which the operator reads."
  @spec printed(result()) :: String.t()
  def printed(result), do: @marker <> Jason.encode!(result)

  defp provision(env, request) do
    options =
      env
      |> ResourceCheck.connection(:tls)
      |> Keyword.put(:parameters, application_name: "ehos-provision", statement_timeout: "20000")

    with :ok <- reached(options),
         {:ok, conn} <- Postgrex.start_link(options),
         {:ok, result} <- Postgrex.transaction(conn, &transaction(&1, request)) do
      result
    else
      # A refusal, or what the transaction rolled back with.
      {:error, %{"reason" => _reason} = result} ->
        result

      {:error, _reason} ->
        refused("ProvisioningFailed", "The connection failed during the provisioning.")

      %{"reason" => _reason} = refusal ->
        refusal
    end
  rescue
    # A connection lost in a statement: the server drops the transaction, and the Job still says
    # why it did not provision.
    _error in DBConnection.ConnectionError ->
      refused("ProvisioningFailed", "The connection failed during the provisioning.")
  end

  # D-170: the first of the check's lines that fails says why the Job could not begin.
  defp reached(options) do
    case ResourceCheck.reached(options) do
      :ok -> :ok
      {:failed, lines} -> lines |> Enum.find(&(not &1["passed"])) |> unreached()
    end
  end

  defp unreached(%{"name" => "reachable", "message" => message}),
    do:
      refused(
        "DatabaseUnreachable",
        message <> " Check the host, the port and the address ranges of its entry."
      )

  defp unreached(%{"name" => "certificate", "message" => message}),
    do: refused("CertificateNotVerified", message <> " Correct the ca or the host of its entry.")

  defp unreached(%{"message" => message}),
    do:
      refused(
        "ManagingRoleRefused",
        message <> ". Correct the password in its managingRoleSecret, or the role's rights."
      )

  @doc """
  Provisions `request` on `conn`, inside the transaction `Postgrex.transaction/2` opened: answers
  the result once it provisioned, and rolls the whole back with the refusal otherwise, or with
  the result a statement the server refused gives (`statement_refused/1`): PostgreSQL's message
  alone, since a Postgrex error also names its statement, which may hold a verifier.
  """
  @spec transaction(DBConnection.t(), request()) :: result() | no_return()
  def transaction(conn, request) do
    query = fn sql, params -> Postgrex.query!(conn, sql, params).rows end

    case provisioned(query, request) do
      %{"provisioned" => true} = result -> result
      refusal -> Postgrex.rollback(conn, refusal)
    end
  rescue
    error in Postgrex.Error -> Postgrex.rollback(conn, statement_refused(error))
  end

  @doc """
  The result a statement the server refused gives: `ManagingRoleRefused` when the managing role
  lacks a privilege, `ProvisioningFailed` otherwise, each with PostgreSQL's message alone, never
  the statement.

      iex> Ehos.Operator.Provision.statement_refused(%Postgrex.Error{postgres: %{code: :insufficient_privilege, message: "permission denied to create role"}, query: "CREATE ROLE"})
      %{"provisioned" => false, "reason" => "ManagingRoleRefused", "message" => "The server refuses the managing role: permission denied to create role. Give the role the rights its check lists."}
  """
  @spec statement_refused(Postgrex.Error.t()) :: result()
  def statement_refused(%Postgrex.Error{postgres: %{code: :insufficient_privilege, message: m}}),
    do:
      refused(
        "ManagingRoleRefused",
        "The server refuses the managing role: #{m}. Give the role the rights its check lists."
      )

  def statement_refused(%Postgrex.Error{postgres: %{message: message}}),
    do:
      refused(
        "ProvisioningFailed",
        "The server refused a statement: #{message}. The provisioning Job's log says which."
      )

  def statement_refused(%Postgrex.Error{}),
    do: refused("ProvisioningFailed", "The connection failed during the provisioning.")

  @doc """
  What the Job's variables ask for. Raises `ArgumentError`, naming the variable alone, when one is
  missing or is not what `Ehos.Operator.ProvisionJob` sets.
  """
  @spec request(%{optional(String.t()) => String.t()}) :: request()
  def request(env) do
    application = matching!(env, "EHOS_APPLICATION", &Ehos.Cluster.application_name?/1)
    environment = matching!(env, "EHOS_ENVIRONMENT", &(&1 =~ @environment_pattern))
    schema = Binding.schema_name(application, environment)

    # PostgreSQL cuts a longer name to 63 bytes, where the claim would not find it.
    unless Binding.schema?(schema),
      do: raise(ArgumentError, "EHOS_APPLICATION and EHOS_ENVIRONMENT name too long a schema")

    password? = &(&1 =~ @password_pattern)

    %{
      binding: %Binding{
        application: application,
        environment: environment,
        resource: "external",
        schema: schema
      },
      passwords: %{
        owner: matching!(env, "EHOS_OWNER_PASSWORD", password?),
        app: matching!(env, "EHOS_RUNTIME_PASSWORD", password?)
      },
      limits: %{
        owner: limit!(env, "EHOS_OWNER_CONNECTION_LIMIT"),
        app: limit!(env, "EHOS_RUNTIME_CONNECTION_LIMIT")
      },
      administrator:
        case Map.get(env, "EHOS_ADMINISTRATOR_ROLE", "") do
          "" -> nil
          role -> role
        end
    }
  end

  defp matching!(env, name, valid?) do
    value = JobEnvironment.fetch!(env, name)
    if valid?.(value), do: value, else: raise(ArgumentError, "#{name} is not one EHOS sets")
  end

  defp limit!(env, name) do
    case Integer.parse(JobEnvironment.fetch!(env, name)) do
      {limit, ""} when limit > 0 -> limit
      _other -> raise ArgumentError, "#{name} is not one EHOS sets"
    end
  end

  @doc """
  Provisions `request` with `query`, run as the managing role in one transaction, and answers the
  result. A refused claim changes nothing; a statement the server refuses raises.
  """
  @spec provisioned(query(), request()) :: result()
  def provisioned(query, %{binding: binding} = request) do
    _rows = query.("SET LOCAL createrole_self_grant = ''", [])
    roles = Map.new([:owner, :app | Binding.groups()], &{&1, Binding.role_name(binding, &1)})

    with {:ok, found} <- claimed(query, binding, roles),
         :ok <- schema_free(query, binding, roles, found) do
      Enum.each([:owner, :app], &login_role(query, request, roles, found, &1))
      Enum.each(Binding.groups(), &group(query, binding, roles, found, &1))
      schema(query, binding, roles.owner)
      administered(query, roles, request.administrator)

      %{
        "provisioned" => true,
        "reason" => "Provisioned",
        "message" => "The roles, the groups and the schema #{binding.schema} are in place."
      }
    end
  end

  # D-170: a role of the binding's names that is there is one the managing role made for this
  # binding, which its comment says. From PostgreSQL 16, CREATE ROLE gives its maker ADMIN OPTION
  # on the role, recorded as granted by the bootstrap superuser, oid 10, which only a superuser can
  # record as a grant's grantor: so a role another role made and then granted to the managing role
  # WITH ADMIN, its comment copied, is not taken for one it made. Answers those found.
  defp claimed(query, binding, roles) do
    rows =
      query.(
        """
        SELECT r.rolname, pg_catalog.shobj_description(r.oid, 'pg_authid'),
          EXISTS (
            SELECT FROM pg_catalog.pg_auth_members a
            WHERE a.roleid = r.oid AND a.admin_option AND a.grantor = 10
              AND a.member = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
          )
        FROM pg_catalog.pg_roles r WHERE r.rolname = ANY($1)
        """,
        [Map.values(roles)]
      )

    found = Map.new(rows, fn [name, comment, administered] -> {name, {comment, administered}} end)

    taken =
      for {role, name} <- roles,
          {comment, administered} <- [Map.get(found, name)],
          comment != Binding.comment(binding, role) or not administered,
          do: name

    case Enum.sort(taken) do
      [] ->
        {:ok, found}

      names ->
        refused(
          "RoleTaken",
          "The role #{Enum.join(names, ", ")} is there and is not one EHOS made for " <>
            "#{binding.application} in #{binding.environment}. The administrator of the " <>
            "database renames or drops it."
        )
    end
  end

  # D-170: a schema there is this binding's owner role's; one another role owns is refused, and
  # so is one whose owner role is gone, which is data kept from a binding that is gone.
  defp schema_free(query, binding, roles, found) do
    owners =
      query.(
        "SELECT pg_catalog.pg_get_userbyid(nspowner)::text FROM pg_catalog.pg_namespace " <>
          "WHERE nspname = $1",
        [binding.schema]
      )

    cond do
      owners in [[], [[roles.owner]]] ->
        :ok

      Map.has_key?(found, roles.owner) ->
        refused(
          "SchemaTaken",
          "The schema #{binding.schema} is owned by another role. The administrator of the " <>
            "database moves it, or gives it to #{roles.owner}."
        )

      true ->
        refused(
          "SchemaLeft",
          "The schema #{binding.schema} is there without its roles: its data was kept from an " <>
            "earlier deployment whose roles are gone. The administrator of the database moves " <>
            "or drops it."
        )
    end
  end

  defp login_role(query, request, roles, found, role) do
    name = quoted(roles[role])
    password = literal(verifier(request.passwords[role]))
    limit = request.limits[role]

    if Map.has_key?(found, roles[role]) do
      query.("ALTER ROLE #{name} WITH LOGIN CONNECTION LIMIT #{limit} PASSWORD #{password}", [])
    else
      query.("CREATE ROLE #{name} WITH LOGIN CONNECTION LIMIT #{limit} PASSWORD #{password}", [])
      commented(query, request.binding, roles, role)
    end
  end

  defp group(query, binding, roles, found, group) do
    unless Map.has_key?(found, roles[group]) do
      query.("CREATE ROLE #{quoted(roles[group])} WITH NOLOGIN", [])
      commented(query, binding, roles, group)
    end
  end

  defp commented(query, binding, roles, role),
    do:
      query.(
        "COMMENT ON ROLE #{quoted(roles[role])} IS #{literal(Binding.comment(binding, role))}",
        []
      )

  # From PostgreSQL 16, a role that makes another holds ADMIN OPTION on it and may not act as it:
  # it takes SET on the owner role for the one statement, and gives it back.
  defp schema(query, binding, owner) do
    if query.("SELECT FROM pg_catalog.pg_namespace WHERE nspname = $1", [binding.schema]) == [] do
      owner = quoted(owner)
      query.("GRANT #{owner} TO CURRENT_USER WITH INHERIT FALSE, SET TRUE", [])
      query.("CREATE SCHEMA #{quoted(binding.schema)} AUTHORIZATION #{owner}", [])
      query.("REVOKE #{owner} FROM CURRENT_USER", [])
    end

    :ok
  end

  # D-170: the administrator grants a group as themselves, never signing in as the managing role.
  defp administered(_query, _roles, nil), do: :ok

  defp administered(query, roles, administrator) do
    for group <- Binding.groups() do
      query.(
        "GRANT #{quoted(roles[group])} TO #{quoted(administrator)} " <>
          "WITH ADMIN TRUE, INHERIT FALSE, SET FALSE",
        []
      )
    end

    :ok
  end

  @doc """
  The SCRAM-SHA-256 verifier of `password`, as PostgreSQL stores it, with a new salt each time: a
  statement that sets a password sends this in its place, so the password reaches no server's log
  (D-170). The operator's passwords are ASCII, which SASLprep leaves as they are.

      iex> "SCRAM-SHA-256$4096:" <> _rest = Ehos.Operator.Provision.verifier("secret")
  """
  @spec verifier(String.t()) :: String.t()
  def verifier(password) do
    salt = :crypto.strong_rand_bytes(16)
    salted = :crypto.pbkdf2_hmac(:sha256, password, salt, @iterations, 32)
    stored = :crypto.hash(:sha256, :crypto.mac(:hmac, :sha256, salted, "Client Key"))
    server = :crypto.mac(:hmac, :sha256, salted, "Server Key")

    "SCRAM-SHA-256$#{@iterations}:#{Base.encode64(salt)}$" <>
      "#{Base.encode64(stored)}:#{Base.encode64(server)}"
  end

  # A name as an identifier, as quote_ident writes it: the chart lets an administrator's role hold
  # . @ + and -, and a database's name may be a reserved word (#1637).
  defp quoted(name), do: ~s|"| <> String.replace(name, ~s|"|, ~s|""|) <> ~s|"|

  defp literal(text), do: "'" <> String.replace(text, "'", "''") <> "'"

  defp refused(reason, message),
    do: %{"provisioned" => false, "reason" => reason, "message" => message}
end
