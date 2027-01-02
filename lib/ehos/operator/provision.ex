defmodule Ehos.Operator.Provision do
  @moduledoc """
  Makes a binding's roles and schema on a PostgreSQL database outside the installation (D-170),
  from the provisioning Job in `ehos-data` that `Ehos.Operator.ProvisionJob` makes, connected as
  the managing role, and drops them when the binding's data is dropped. The operator connects to
  no database and reads no Secret there: the Job mounts the managing role's Secret and the two
  roles' passwords the operator wrote.

  In one transaction, after `createrole_self_grant` is set empty on it so the managing role
  inherits no role it makes, and once the managing role holds `CONNECT WITH GRANT OPTION` on the
  database (D-189):

    1. the claim: a role of the binding's four names that is there must be one the managing role
       made for this application in this environment, which its comment says
       (`Ehos.Operator.Binding.comment/2`), and the schema, when it is there, must be owned by the
       binding's owner role;
    2. the owner and the runtime roles, which log in with their connection limits and their
       passwords, each sent as the SCRAM-SHA-256 verifier this module computes, never in clear;
    3. the schema's two group roles, which do not log in (D-171); when the schema is not there
       and the groups are, kept from data that is gone, every `ADMIN OPTION` the managing role
       gave on them is taken back, with each grant made with it, before step 5 gives them to the
       administrator again (#1708);
    4. the schema, owned by the owner role: the managing role, which holds `ADMIN OPTION` on the
       owner role and may not act as it, is granted `SET` on it for the statement and has it
       taken back after;
    5. when the chart names an `administratorRole`, each group granted to it
       `WITH ADMIN TRUE, INHERIT FALSE, SET FALSE`;
    6. `CONNECT` on the database granted to the four roles, and read back from the database's
       list of grants (D-189): they connect through their own grant, not `PUBLIC`'s, which the
       check asks the administrator to take away.

  A role it makes carries the binding's comment, which it writes only when it makes the role, and,
  when the binding's data is dropped with its deployment, the drop mark after it (`drop_mark/0`):
  never on a role that is there already. Told that an earlier deployment had the binding's data
  ready, it makes no schema that is not there, and refuses (`DataGone`): the database may now be
  another behind the same name (D-170). Every name goes into a statement quoted as an identifier,
  the database's as `current_database()` gives it. A provisioning that stops at any statement leaves nothing, a
  membership of the managing role's included.

  Asked to remove (`EHOS_ACTION=remove`), it drops the binding's two roles and two groups in one
  transaction, only when each one there carries the binding's comment with the drop mark and was
  made by the managing role, and only once the reclaim Job has dropped the binding's schema; with
  PostgreSQL's plain `DROP ROLE`, which refuses a role that still owns anything: it drops or
  reassigns nothing a role owns (`removed/2`), and takes back first the `CONNECT` it granted. Run
  before the reclaim Job, it says whether there is a schema of the binding's to drop, and grants
  the owner role `CONNECT`, which the reclaim Job signs in with.

  Before it connects, it compares the CA and the managing role it signs in with against what the
  pass of the resource's check signed in with, which the operator gives it, and refuses another
  (`as_checked/3`). It reads the CA once, and verifies the server against what it compared.

  It prints the result as one line of JSON after `marker/0`, which the operator reads from the
  pod's log: `provisioned` or `removed`, or why not, as the reason a deployment or its removal
  waits for. It raises only when its variables are not ones `Ehos.Operator.ProvisionJob` sets, or the CA they
  name cannot be read.

      $ bin/ehos eval "Ehos.Operator.Provision.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` and
  `PGSSLROOTCERT`, and `EHOS_APPLICATION`, `EHOS_ENVIRONMENT`, `EHOS_OWNER_PASSWORD`,
  `EHOS_RUNTIME_PASSWORD`, `EHOS_OWNER_CONNECTION_LIMIT`, `EHOS_RUNTIME_CONNECTION_LIMIT`,
  `EHOS_ADMINISTRATOR_ROLE`, `EHOS_CHECKED_CA_DIGEST`, `EHOS_CHECKED_ROLE`, `EHOS_RECLAIM`,
  `EHOS_DATA_READY` and `EHOS_ACTION`, through
  `Ehos.Operator.JobEnvironment`.
  """

  alias Ehos.Operator.{Binding, JobConnection, JobEnvironment, ProvisionJob, ResourceCheck}

  @marker "ehos-provision "
  # D-170: written after a role's comment, which only a role with CREATEROLE and ADMIN OPTION on
  # it can write.
  @drop_mark "; dropped with its deployment"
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
          administrator: String.t() | nil,
          checked: ProvisionJob.checked()
        }

  @typedoc "What the Job is asked to drop, from its variables: the binding's roles and groups."
  @type removal :: %{binding: Binding.t()}

  @typedoc "A query: a statement and its parameters, answered with the rows."
  @type query :: (String.t(), [term()] -> [[term()]])

  @typedoc """
  The Job's result: `provisioned`, or `removed` when it was asked to remove, with the reason and
  the message of why not.
  """
  @type result :: %{required(String.t()) => String.t() | boolean()}

  @doc "What starts the line of the log that holds the result."
  @spec marker() :: String.t()
  def marker, do: @marker

  @doc """
  What the Job writes after a role's comment when it makes the role for a binding whose data is
  dropped with its deployment, and what a removal drops by (D-170).
  """
  @spec drop_mark() :: String.t()
  def drop_mark, do: @drop_mark

  @doc "Provisions, or removes, from the Job's variables, and prints the result."
  @spec run() :: :ok
  def run do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    env = JobEnvironment.current().variables()

    env
    |> result()
    |> printed()
    |> IO.puts()
  end

  defp result(env) do
    case Map.get(env, "EHOS_ACTION") do
      nil ->
        provisioned_as_checked(env, ResourceCheck.ca(env), request(env))

      "remove" ->
        env
        |> connected(ResourceCheck.ca(env), removal(env), &removal_transaction/2, "removal")
        |> as_removal()

      _other ->
        raise ArgumentError, "EHOS_ACTION is not one EHOS sets"
    end
  end

  @doc """
  Whether the Job signs in with what the pass of the resource's check signed in with, `checked`
  (#1720): the CA it read (`Ehos.Operator.ResourceCheck.ca/1`), which it then verifies the server
  against, and the managing role in the administrator's Secret, both before it connects. A CA or
  a role no check has seen yet is refused, and the deployment waits for the check of the entry as
  it is now.
  """
  @spec as_checked(
          %{optional(String.t()) => String.t()},
          ResourceCheck.ca(),
          ProvisionJob.checked()
        ) :: :ok | result()
  def as_checked(env, ca, checked) do
    case ResourceCheck.signed_in_with(env, ca) do
      %{"caDigest" => ca} when ca != checked.ca_digest ->
        refused(
          "ResourceNotChecked",
          "The entry's ca is not the one the database's check verified the server against. " <>
            "The deployment waits for the check of the ca as it is now."
        )

      %{"role" => role} when role != checked.role ->
        refused(
          "ResourceNotChecked",
          "The managingRoleSecret names another role than the one the database's check signed " <>
            "in as. The deployment waits for the next check, within the hour."
        )

      _same ->
        :ok
    end
  end

  defp provisioned_as_checked(env, ca, request) do
    with :ok <- as_checked(env, ca, request.checked),
         do: connected(env, ca, request, &transaction/2, "provisioning")
  end

  @doc "The line of the log that holds `result`, which the operator reads."
  @spec printed(result()) :: String.t()
  def printed(result), do: @marker <> Jason.encode!(result)

  # `kind` names the Job in what it prints: provisioning or removal. #1747: the connection is given
  # the certificates `ca` holds, so the file is not read again.
  defp connected(env, ca, request, transaction, kind) do
    options =
      env
      |> ResourceCheck.connection(ca)
      |> Keyword.put(:parameters, application_name: "ehos-provision", statement_timeout: "20000")

    with :ok <- reached(options),
         {:ok, conn} <- Postgrex.start_link(options),
         {:ok, result} <-
           Postgrex.transaction(conn, &transaction.(&1, request),
             timeout: JobConnection.call_timeout()
           ) do
      result
    else
      # A refusal, or what the transaction rolled back with.
      {:error, %{"reason" => _reason} = result} ->
        result

      {:error, _reason} ->
        connection_failed(kind)

      %{"reason" => _reason} = refusal ->
        refusal
    end
  rescue
    # A connection lost in a statement: the server drops the transaction, and the Job still says
    # why it did not provision.
    _error in DBConnection.ConnectionError -> connection_failed(kind)
  end

  defp connection_failed(kind),
    do: refused("ProvisioningFailed", "The connection failed during the #{kind}.")

  # D-170: the first of the check's lines that fails says why the Job could not begin.
  defp reached(options) do
    case ResourceCheck.reached(options) do
      :ok -> :ok
      {:failed, lines} -> lines |> Enum.find(&(not &1["passed"])) |> unreached()
    end
  end

  # The check's line says what to do (Ehos.Operator.ResourceCheck).
  defp unreached(%{"name" => "reachable", "message" => message}),
    do: refused("DatabaseUnreachable", message)

  defp unreached(%{"name" => "certificate", "message" => message}),
    do: refused("CertificateNotVerified", message)

  defp unreached(%{"message" => message}), do: refused("ManagingRoleRefused", message)

  # The removal's result says `removed`, and a statement or a connection that failed is a failed
  # removal.
  defp as_removal(%{"provisioned" => done} = result) do
    reason =
      if result["reason"] == "ProvisioningFailed", do: "RemovalFailed", else: result["reason"]

    result
    |> Map.delete("provisioned")
    |> Map.merge(%{"removed" => done, "reason" => reason})
  end

  @doc """
  Provisions `request` on `conn`, inside the transaction `Postgrex.transaction/2` opened: answers
  the result once it provisioned, and rolls the whole back with the refusal otherwise, or with
  the result a statement the server refused gives (`statement_refused/2`): PostgreSQL's message
  alone, since a Postgrex error also names its statement, which may hold a verifier.
  """
  @spec transaction(DBConnection.t(), request()) :: result() | no_return()
  def transaction(conn, request),
    do: in_transaction(conn, &provisioned(&1, request), &done?/1, "provisioning")

  @doc """
  Removes `removal`'s roles and groups on `conn`, inside the transaction `Postgrex.transaction/2`
  opened, as `transaction/2` provisions.
  """
  @spec removal_transaction(DBConnection.t(), removal()) :: result() | no_return()
  def removal_transaction(conn, removal),
    do: in_transaction(conn, &removed(&1, removal), &removal_commits?/1, "removal")

  # `commits?` says which results commit; every other rolls the whole back.
  defp in_transaction(conn, work, commits?, kind) do
    query = fn sql, params -> Postgrex.query!(conn, sql, params).rows end
    result = work.(query)
    if commits?.(result), do: result, else: Postgrex.rollback(conn, result)
  rescue
    error in Postgrex.Error -> Postgrex.rollback(conn, statement_refused(error, kind))
  end

  defp done?(result), do: result["provisioned"] == true

  # A removal before the reclaim Job keeps the owner role's CONNECT it granted (D-189).
  defp removal_commits?(result), do: done?(result) or result["reason"] == "SchemaNotDropped"

  @doc """
  The result a statement the server refused gives, in a Job of `kind`, provisioning or removal:
  `ManagingRoleRefused` when the managing role lacks a privilege, `ProvisioningFailed` otherwise,
  each with PostgreSQL's message alone, never the statement.

      iex> Ehos.Operator.Provision.statement_refused(%Postgrex.Error{postgres: %{code: :insufficient_privilege, message: "permission denied to create role"}, query: "CREATE ROLE"}, "provisioning")
      %{"provisioned" => false, "reason" => "ManagingRoleRefused", "message" => "The server refuses the managing role: permission denied to create role. Give the role the rights its check lists."}
  """
  @spec statement_refused(Postgrex.Error.t(), String.t()) :: result()
  def statement_refused(
        %Postgrex.Error{postgres: %{code: :insufficient_privilege, message: m}},
        _kind
      ),
      do:
        refused(
          "ManagingRoleRefused",
          "The server refuses the managing role: #{m}. Give the role the rights its check lists."
        )

  def statement_refused(%Postgrex.Error{postgres: %{message: message}}, kind),
    do:
      refused(
        "ProvisioningFailed",
        "The server refused a statement: #{message}. The #{kind} Job's log says which."
      )

  def statement_refused(%Postgrex.Error{}, kind), do: connection_failed(kind)

  @doc """
  What the Job's variables ask for. Raises `ArgumentError`, naming the variable alone, when one is
  missing or is not what `Ehos.Operator.ProvisionJob` sets.
  """
  @spec request(%{optional(String.t()) => String.t()}) :: request()
  def request(env) do
    password? = &(&1 =~ @password_pattern)

    %{
      binding: %Binding{
        binding!(env)
        | reclaim: flag!(env, "EHOS_RECLAIM", "delete"),
          data_ready: flag!(env, "EHOS_DATA_READY", "true")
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
        end,
      checked: %{
        ca_digest: matching!(env, "EHOS_CHECKED_CA_DIGEST", &(&1 =~ ~r/\A[0-9a-f]{64}\z/)),
        role: matching!(env, "EHOS_CHECKED_ROLE", &(&1 != ""))
      }
    }
  end

  @doc """
  What the variables of a Job asked to remove ask for: the binding whose roles and groups it
  drops. Raises `ArgumentError`, naming the variable alone, as `request/1` does.
  """
  @spec removal(%{optional(String.t()) => String.t()}) :: removal()
  def removal(env), do: %{binding: binding!(env)}

  defp binding!(env) do
    application = matching!(env, "EHOS_APPLICATION", &Ehos.Cluster.application_name?/1)
    environment = matching!(env, "EHOS_ENVIRONMENT", &(&1 =~ @environment_pattern))
    schema = Binding.schema_name(application, environment)

    # PostgreSQL cuts a longer name to 63 bytes, where the claim would not find it.
    unless Binding.schema?(schema),
      do: raise(ArgumentError, "EHOS_APPLICATION and EHOS_ENVIRONMENT name too long a schema")

    %Binding{
      application: application,
      environment: environment,
      resource: "external",
      schema: schema
    }
  end

  # A variable that is absent, or holds the one value that sets it.
  defp flag!(env, name, value) do
    case Map.fetch(env, name) do
      :error -> false
      {:ok, ^value} -> true
      {:ok, _other} -> raise ArgumentError, "#{name} is not one EHOS sets"
    end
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
    roles = roles(binding)

    with :ok <- may_grant_connect(query),
         {:ok, found} <- claimed(query, binding, roles),
         :ok <- schema_free(query, binding, roles, found),
         :ok <- data_there(query, binding) do
      made? = not schema?(query, binding.schema)
      Enum.each([:owner, :app], &login_role(query, request, roles, found, &1))
      Enum.each(Binding.groups(), &group(query, binding, roles, found, &1))
      if made?, do: taken_back(query, roles, found)
      schema(query, binding, roles.owner)
      administered(query, roles, request.administrator)
      connect_granted(query, binding, Map.values(roles))
    end
  end

  # D-189: the roles it makes connect through a grant of their own, never through PUBLIC's, which
  # the check asks the administrator to take away. A GRANT by a role that holds the privilege
  # without its grant option only warns and grants nothing, so the grant option is asked first,
  # and each grant is read back from the database's own list of grants: a role PUBLIC's grant
  # still reaches would show CONNECT as its effective privilege, granted or not.
  defp may_grant_connect(query) do
    case query.(
           "SELECT has_database_privilege(current_user, current_database(), " <>
             "'CONNECT WITH GRANT OPTION')",
           []
         ) do
      [[true]] ->
        :ok

      [[false]] ->
        refused(
          "ManagingRoleRefused",
          "The managing role may not grant CONNECT on the database. As the owner of the " <>
            "database, run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION."
        )
    end
  end

  defp connect_granted(query, binding, names) do
    :ok = grants_held(query)
    granted_connect(query, names -- connect_holders(query, names))

    case names -- connect_holders(query, names) do
      [] ->
        %{
          "provisioned" => true,
          "reason" => "Provisioned",
          "message" => "The roles, the groups and the schema #{binding.schema} are in place."
        }

      missing ->
        not_granted(missing)
    end
  end

  defp not_granted(missing),
    do:
      refused(
        "ManagingRoleRefused",
        "The server did not grant CONNECT on the database to " <>
          "#{Enum.join(Enum.sort(missing), ", ")}. As the owner of the database, run GRANT " <>
          "CONNECT ON DATABASE ... TO the managing role WITH GRANT OPTION."
      )

  # A GRANT or REVOKE on the database writes its one row in pg_database, which two transactions
  # cannot both update: the second fails ("tuple concurrently updated") once the first commits.
  # Each Job takes this lock before it reads the grants, held to its commit, so the Jobs of one
  # database write it one after the other; a role that holds its grant already is granted nothing
  # again. An advisory lock is the database's own, so Jobs of two databases do not wait for each
  # other.
  @grants_lock 0x45484447

  defp grants_held(query) do
    _rows = query.("SELECT pg_advisory_xact_lock($1)", [@grants_lock])
    :ok
  end

  defp granted_connect(_query, []), do: :ok

  # Under grants_held/1.
  defp granted_connect(query, names) do
    query.(
      "GRANT CONNECT ON DATABASE #{quoted(database(query))} TO " <>
        Enum.map_join(Enum.sort(names), ", ", &quoted/1),
      []
    )

    :ok
  end

  # Those of `names` the managing role granted CONNECT, read from the database's own list.
  defp connect_holders(query, names) do
    query.(
      """
      SELECT r.rolname FROM pg_catalog.pg_database d, aclexplode(d.datacl) a
      JOIN pg_catalog.pg_roles r ON r.oid = a.grantee
      WHERE d.datname = current_database() AND a.privilege_type = 'CONNECT'
        AND a.grantor = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
        AND r.rolname = ANY($1)
      """,
      [names]
    )
    |> List.flatten()
  end

  defp database(query) do
    [[database]] = query.("SELECT current_database()::text", [])
    database
  end

  defp roles(binding),
    do: Map.new([:owner, :app | Binding.groups()], &{&1, Binding.role_name(binding, &1)})

  # D-170: a role of the binding's names that is there is one the managing role made for this
  # binding, which its comment says, and made for data kept or dropped as this binding's is, which
  # the drop mark says. A binding whose data is dropped taking a role made for kept data, such as
  # a removed production environment's of the same name, would let its teardown drop that data;
  # a binding whose data is kept taking a marked role would leave its data under roles a later
  # teardown takes for its own (D-100, D-101). Answers those found.
  defp claimed(query, binding, roles) do
    found = roles_found(query, roles)

    with :ok <- taken(binding, roles, found), :ok <- kept(binding, roles, found) do
      {:ok, found}
    end
  end

  defp taken(binding, roles, found) do
    taken =
      for {role, name} <- roles,
          {comment, administered} <- [Map.get(found, name)],
          comment not in [Binding.comment(binding, role), marked(binding, role)] or
            not administered,
          do: name

    case Enum.sort(taken) do
      [] ->
        :ok

      names ->
        refused(
          "RoleTaken",
          "The role #{Enum.join(names, ", ")} is there and is not one EHOS made for " <>
            "#{binding.application} in #{binding.environment}. The administrator of the " <>
            "database renames or drops it."
        )
    end
  end

  defp kept(binding, roles, found) do
    other =
      for {role, name} <- roles,
          {comment, _administered} <- [Map.get(found, name)],
          comment != expected_comment(binding, role),
          do: name

    case Enum.sort(other) do
      [] -> :ok
      names -> refused("DataKept", kept_message(binding, names))
    end
  end

  defp expected_comment(%Binding{reclaim: true} = binding, role), do: marked(binding, role)
  defp expected_comment(binding, role), do: Binding.comment(binding, role)

  defp kept_message(%Binding{reclaim: true}, names),
    do:
      "The role #{Enum.join(names, ", ")} was made for data that is kept, and this " <>
        "deployment's data is dropped with it: EHOS does not take that data. The " <>
        "administrator of the database drops the kept roles and schema, or keeps them."

  defp kept_message(_binding, names),
    do:
      "The role #{Enum.join(names, ", ")} was made for data that is dropped with its " <>
        "deployment, and this deployment's data is kept: EHOS does not keep its data under " <>
        "it. The administrator of the database drops the roles and the schema left there."

  # From PostgreSQL 16, CREATE ROLE gives its maker ADMIN OPTION on the role, recorded as granted
  # by the bootstrap superuser, oid 10, which only a superuser can record as a grant's grantor: so
  # a role another role made and then granted to the managing role WITH ADMIN, its comment copied,
  # is not taken for one it made.
  defp roles_found(query, roles) do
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
    |> Map.new(fn [name, comment, administered] -> {name, {comment, administered}} end)
  end

  defp marked(binding, role), do: Binding.comment(binding, role) <> @drop_mark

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

  # D-170: an earlier deployment had this binding's data ready, so a schema that is not there is
  # data gone, or another database behind the same name: nothing is made in its place.
  defp data_there(_query, %Binding{data_ready: false}), do: :ok

  defp data_there(query, binding) do
    if schema?(query, binding.schema),
      do: :ok,
      else:
        refused(
          "DataGone",
          "The schema #{binding.schema} is not on the database, though an earlier deployment " <>
            "had its data ready there: the entry's host, port or database may now name " <>
            "another database, or the schema was dropped. EHOS makes no empty schema in its " <>
            "place. If the schema was dropped on purpose, a person who manages resources starts " <>
            "the application again without data on the page of the environment, then deploys " <>
            "a new version. If not, the administrator of the installation puts the entry or the " <>
            "data back."
        )
  end

  defp schema?(query, schema),
    do: query.("SELECT FROM pg_catalog.pg_namespace WHERE nspname = $1", [schema]) != []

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

  # D-170: the drop mark only on a role it makes, and only for a binding whose data is dropped
  # with its deployment.
  defp commented(query, binding, roles, role) do
    comment = if binding.reclaim, do: marked(binding, role), else: Binding.comment(binding, role)
    query.("COMMENT ON ROLE #{quoted(roles[role])} IS #{literal(comment)}", [])
  end

  # From PostgreSQL 16, a role that makes another holds ADMIN OPTION on it and may not act as it:
  # it takes SET on the owner role for the one statement, and gives it back.
  defp schema(query, binding, owner) do
    unless schema?(query, binding.schema) do
      owner = quoted(owner)
      query.("GRANT #{owner} TO CURRENT_USER WITH INHERIT FALSE, SET TRUE", [])
      query.("CREATE SCHEMA #{quoted(binding.schema)} AUTHORIZATION #{owner}", [])
      query.("REVOKE #{owner} FROM CURRENT_USER", [])
    end

    :ok
  end

  # #1708, D-187: a schema made again over groups kept from data that is gone gives none of the
  # old grants of those groups to the new data. Every role loses the ADMIN OPTION the managing
  # role gave it, the administrator's now included, and with CASCADE every grant of the group it
  # made: a former administrator, and the people any administrator gave the group to for the old
  # data, reach nothing the new schema holds. `administered/3` then grants the groups to the
  # administrator again. The hourly check takes back only the groups of a schema that is there.
  defp taken_back(query, roles, found) do
    kept = for group <- Binding.groups(), Map.has_key?(found, roles[group]), do: roles[group]
    ResourceCheck.taken_back(query, kept, nil)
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
  Drops `removal`'s two roles and two groups with `query`, run as the managing role in one
  transaction, and answers the result: `provisioned` stands for done, which `run/0` prints as
  `removed`. Each role there must carry the binding's comment with the drop mark and be one the
  managing role made (D-170), or none is dropped (`RoleKept`). While the binding's owner role owns
  the schema, none is dropped either (`SchemaNotDropped`): the reclaim Job drops the schema first,
  as that role. A schema another role owns is not the binding's, and does not hold the roles. A
  role already gone is not looked for again, so a removal that stopped is finished by the next,
  and one with nothing of the binding's to drop is done. A statement the server refuses, such as
  the drop of a role that still owns something, raises.
  """
  @spec removed(query(), removal()) :: result()
  def removed(query, %{binding: binding}) do
    roles = roles(binding)
    found = roles_found(query, roles)

    unmarked =
      for {role, name} <- roles,
          {comment, administered} <- [Map.get(found, name)],
          comment != marked(binding, role) or not administered,
          do: name

    cond do
      unmarked != [] ->
        {subject, object} = roles_phrase(Enum.sort(unmarked))

        refused(
          "RoleKept",
          "#{subject} not made by EHOS to be dropped with #{binding.application} in " <>
            "#{binding.environment}: EHOS keeps #{object}, the binding's other roles and its " <>
            "schema. The administrator of the database drops #{object}."
        )

      owned_by?(query, binding.schema, roles.owner) ->
        with :ok <- reclaimable(query, roles.owner),
             do:
               refused(
                 "SchemaNotDropped",
                 "The schema #{binding.schema} is still there: its roles are dropped only once " <>
                   "the reclaim Job has dropped it."
               )

      true ->
        dropped(query, binding, roles, found)
    end
  end

  defp roles_phrase([name]), do: {"The role #{name} is", "it"}
  defp roles_phrase(names), do: {"The roles #{Enum.join(names, ", ")} are", "them"}

  defp owned_by?(query, schema, owner),
    do:
      query.(
        "SELECT pg_catalog.pg_get_userbyid(nspowner)::text FROM pg_catalog.pg_namespace " <>
          "WHERE nspname = $1",
        [schema]
      ) == [[owner]]

  # D-189: the reclaim Job signs in as the owner role, which a provisioning before D-189 granted no
  # CONNECT of its own: it gets one, kept, since the removal's answer before the reclaim commits,
  # and read back, so a managing role without the grant option is said, not met at sign-in.
  defp reclaimable(query, owner) do
    with :ok <- may_grant_connect(query), :ok <- grants_held(query) do
      granted_connect(query, [owner] -- connect_holders(query, [owner]))
      if connect_holders(query, [owner]) == [owner], do: :ok, else: not_granted([owner])
    end
  end

  # The groups first, then the runtime role, then the owner; each loses the CONNECT the managing
  # role granted it (D-189) first, which DROP ROLE would refuse.
  defp dropped(query, binding, roles, found) do
    database = database(query)
    :ok = grants_held(query)

    for role <- [:read, :write, :app, :owner], Map.has_key?(found, roles[role]) do
      query.("REVOKE CONNECT ON DATABASE #{quoted(database)} FROM #{quoted(roles[role])}", [])
      query.("DROP ROLE #{quoted(roles[role])}", [])
    end

    %{
      "provisioned" => true,
      "reason" => "Removed",
      "message" => "The roles and the groups of #{binding.schema} are dropped."
    }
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
