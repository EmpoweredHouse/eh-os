defmodule Ehos.Operator.ResourceCheck do
  @moduledoc """
  Checks a PostgreSQL database outside the installation (D-170), from the check Job in `ehos-data`
  that `Ehos.Operator.ResourceCheckJob` makes, connected as the managing role. The operator
  connects to no database and never reads the managing role's Secret: the Job mounts it.

  It checks, in this order, and stops at the first of the first five that fails, since what
  follows needs it:

    * `reachable`: the server answers at its host and port;
    * `certificate`: the server offers TLS, and its certificate verifies by the host's name
      against the entry's `ca` alone;
    * `signIn`: the managing role signs in;
    * `tlsRequired`: the server refuses the managing role a connection without TLS;
    * `version`: PostgreSQL 16 or later, and the major version the chart lists;
    * `superuser`, `createDatabase`, `createRole`: the managing role is no superuser, may not
      create databases, and may create roles;
    * `memberships`: the managing role is a member, itself or through another role, of no role
      but an `ehos_` one: not of a provider's administrator role, nor of a predefined role;
    * `publicDatabase`: `PUBLIC` holds no `CREATE` or `TEMPORARY` on the database;
    * `publicConnect`: `PUBLIC` holds no `CONNECT` on another database that takes connections, a
      provider's own aside;
    * `administratorRole`, when the chart names one: the role exists, is not the managing role,
      and is not a role a provider gives every user.

  Where every line passes, the `administratorRole`'s too, it grants each schema's group, which the managing role
  made, to that role again, `WITH ADMIN TRUE, INHERIT FALSE, SET FALSE`, so a role named after
  the group was made gets the grant. Then it reads each group's direct members, but the managing
  role: how many, and up to twenty, each with what it may do with the group.

  It prints the result as one line of JSON after `marker/0`, which the operator reads from the
  pod's log; a check that fails is a result, and the Job succeeds. It raises only when it cannot
  finish, which the operator reports as a check that did not run.

      $ bin/ehos eval "Ehos.Operator.ResourceCheck.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` and
  `PGSSLROOTCERT`, and `EHOS_RESOURCE_VERSION` and `EHOS_ADMINISTRATOR_ROLE`, through
  `Ehos.Operator.JobEnvironment`.
  """

  alias Ehos.Cluster.V1Alpha1.EhosResource
  alias Ehos.Operator.JobEnvironment

  @marker "ehos-resource-check "
  @minimum_version 16
  # D-170: the status lists this many groups, 100 schemas, and counts the rest.
  @listed_groups 200
  # Databases a provider keeps for itself, which its administrator cannot take CONNECT on. The
  # runs on each cloud settle this list (D-170, "More information").
  @providers_databases ~w(cloudsqladmin rdsadmin azure_maintenance azure_sys)
  # Roles a provider makes every user it creates a member of: a group granted to one reaches every
  # such user. The runs on each cloud settle this list too.
  @providers_roles ~w(cloudsqlsuperuser rds_superuser azure_pg_admin)

  @typedoc "One line of the check: its name, whether it passed, and what it found."
  @type line :: %{required(String.t()) => String.t() | boolean()}

  @typedoc "A query: a statement and its parameters, answered with the rows."
  @type query :: (String.t(), [term()] -> [[term()]])

  @typedoc "The check's result, as the status holds it."
  @type result :: %{required(String.t()) => term()}

  @doc "What starts the line of the log that holds the result."
  @spec marker() :: String.t()
  def marker, do: @marker

  @doc "Checks the database from the Job's variables and prints the result."
  @spec run() :: :ok
  def run do
    {:ok, _started} = Application.ensure_all_started(:postgrex)
    env = JobEnvironment.current().variables()
    env |> check() |> printed() |> IO.puts()
    :ok
  end

  @doc "The line of the log that holds `result`, which the operator reads."
  @spec printed(result()) :: String.t()
  def printed(result), do: @marker <> Jason.encode!(result)

  defp check(env) do
    with {:ok, lines} <- signed_in(env),
         {:ok, conn} <- Postgrex.start_link(connection(env, :tls)) do
      {:ok, result} =
        Postgrex.transaction(conn, fn conn ->
          checked(
            fn sql, params -> Postgrex.query!(conn, sql, params).rows end,
            listed_version(env),
            administrator(env),
            lines
          )
        end)

      result
    else
      {:failed, lines} -> %{"checks" => lines}
    end
  end

  # The first four lines: each opens a connection of its own, which says why it failed where a
  # pool would not.
  defp signed_in(env) do
    with {:ok, state} <- probe(connection(env, :tls)) do
      :ok = Postgrex.Protocol.disconnect(%RuntimeError{message: "checked"}, state)

      lines = [
        passed("reachable", "The server answers at #{env["PGHOST"]}:#{env["PGPORT"]}."),
        passed("certificate", "Its certificate verifies by name against the entry's ca."),
        passed("signIn", "The managing role signs in.")
      ]

      {:ok, lines ++ [plain(env)]}
    end
  end

  # Postgrex's pool keeps a failed connection's reason to its log; the protocol's own connect,
  # which the pool calls, returns it. Postgrex hides that module from its docs, so a Postgrex
  # upgrade may change it: this module's tests of each failure, and the cluster test, show it.
  defp probe(options) do
    case Postgrex.Protocol.connect([types: Postgrex.DefaultTypes] ++ options) do
      {:ok, state} -> {:ok, state}
      {:error, error} -> {:failed, failed_connection(error)}
    end
  end

  # D-170: the server refuses a connection without TLS, which a managed instance's pg_hba does.
  defp plain(env) do
    case Postgrex.Protocol.connect([types: Postgrex.DefaultTypes] ++ connection(env, :plain)) do
      {:ok, state} ->
        :ok = Postgrex.Protocol.disconnect(%RuntimeError{message: "checked"}, state)

        failed(
          "tlsRequired",
          "The server takes the managing role's connection without TLS. Make it refuse one."
        )

      {:error, _refused} ->
        passed("tlsRequired", "The server refuses a connection without TLS.")
    end
  end

  @doc """
  The lines a failed connection gives, the first four in order up to the one that failed, from
  the error one connection attempt returned.

      iex> [reachable] = Ehos.Operator.ResourceCheck.failed_connection(%DBConnection.ConnectionError{message: "tcp connect (db.example.com:5432): timeout"})
      iex> {reachable["name"], reachable["passed"]}
      {"reachable", false}
  """
  @spec failed_connection(Exception.t()) :: [line()]
  def failed_connection(%DBConnection.ConnectionError{message: "tcp " <> _rest} = error),
    do: [failed("reachable", "The server does not answer: #{Exception.message(error)}.")]

  def failed_connection(%DBConnection.ConnectionError{message: "ssl " <> _rest} = error) do
    [
      passed("reachable", "The server answers."),
      failed(
        "certificate",
        "The server's certificate does not verify against the entry's ca, for its host's " <>
          "name: #{Exception.message(error)}."
      )
    ]
  end

  def failed_connection(%Postgrex.Error{postgres: nil, message: "ssl not available"}) do
    [
      passed("reachable", "The server answers."),
      failed("certificate", "The server does not offer TLS.")
    ]
  end

  def failed_connection(%Postgrex.Error{postgres: %{message: message}}) do
    [
      passed("reachable", "The server answers."),
      passed("certificate", "Its certificate verifies by name against the entry's ca."),
      failed("signIn", "The server refuses the managing role: #{message}")
    ]
  end

  def failed_connection(error),
    do: [failed("reachable", "The server does not answer: #{Exception.message(error)}.")]

  @doc """
  The checks after a connection, run with `query` as the managing role, in one transaction:
  `version` is the major version the chart lists, `administrator` the `administratorRole`, or nil,
  and `lines` what the connection found. Raises when a statement fails.
  """
  @spec checked(query(), pos_integer(), String.t() | nil, [line()]) :: result()
  def checked(query, version, administrator, lines) do
    [[number, server_version]] =
      query.(
        "SELECT current_setting('server_version_num')::int, current_setting('server_version')",
        []
      )

    case version(number, version) do
      %{"passed" => true} = line ->
        lines
        |> Kernel.++([line | role(query)])
        |> Kernel.++(public(query))
        |> administered(query, administrator)
        |> Map.put("serverVersion", server_version)

      line ->
        %{"checks" => lines ++ [line], "serverVersion" => server_version}
    end
  end

  defp version(number, listed) do
    major = div(number, 10_000)

    cond do
      major < @minimum_version ->
        failed("version", "The server runs PostgreSQL #{major}; EHOS needs 16 or later.")

      major != listed ->
        failed(
          "version",
          "The server runs PostgreSQL #{major}, and the chart lists #{listed}. " <>
            "Correct the entry's version."
        )

      true ->
        passed("version", "The server runs PostgreSQL #{major}, as the chart lists.")
    end
  end

  defp role(query) do
    [[superuser, create_database, create_role]] =
      query.(
        "SELECT rolsuper, rolcreatedb, rolcreaterole FROM pg_catalog.pg_roles " <>
          "WHERE rolname = current_user",
        []
      )

    [
      line(not superuser, "superuser", "The managing role is no superuser.", superuser_fix()),
      line(
        not create_database,
        "createDatabase",
        "The managing role may not create databases.",
        "The managing role may create databases. Run ALTER ROLE with NOCREATEDB for it."
      ),
      line(
        create_role,
        "createRole",
        "The managing role may create roles.",
        "The managing role may not create roles. Run ALTER ROLE with CREATEROLE for it."
      ),
      memberships(query)
    ]
  end

  defp superuser_fix,
    do: "The managing role is a superuser. Give EHOS a role of its own that is not one."

  # D-170: a member, itself or through another role, of no role but those it made, which EHOS
  # names ehos_. `\_` matches the underscore alone.
  defp memberships(query) do
    rows =
      query.(
        """
        WITH RECURSIVE held(oid) AS (
          SELECT roleid FROM pg_catalog.pg_auth_members
          WHERE member = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
          UNION
          SELECT a.roleid FROM pg_catalog.pg_auth_members a JOIN held ON a.member = held.oid
        )
        SELECT r.rolname FROM held JOIN pg_catalog.pg_roles r ON r.oid = held.oid
        WHERE r.rolname NOT LIKE 'ehos\\_%' ORDER BY r.rolname
        """,
        []
      )

    case List.flatten(rows) do
      [] ->
        passed("memberships", "The managing role is a member of no role but EHOS's own.")

      roles ->
        failed(
          "memberships",
          "The managing role is a member of #{Enum.join(roles, ", ")}. Revoke each from it."
        )
    end
  end

  defp public(query) do
    [[create, temporary]] =
      query.(
        "SELECT has_database_privilege('public', current_database(), 'CREATE'), " <>
          "has_database_privilege('public', current_database(), 'TEMPORARY')",
        []
      )

    others =
      query.(
        "SELECT datname FROM pg_catalog.pg_database WHERE datallowconn " <>
          "AND datname <> current_database() AND NOT (datname = ANY($1)) " <>
          "AND has_database_privilege('public', oid, 'CONNECT') ORDER BY datname",
        [@providers_databases]
      )

    [
      public_database(create, temporary),
      case List.flatten(others) do
        [] ->
          passed("publicConnect", "PUBLIC may connect to no other database.")

        names ->
          failed(
            "publicConnect",
            "PUBLIC may connect to #{Enum.join(names, ", ")}. " <>
              "Run REVOKE CONNECT ON DATABASE ... FROM PUBLIC for each."
          )
      end
    ]
  end

  defp public_database(false, false),
    do: passed("publicDatabase", "PUBLIC holds no CREATE or TEMPORARY on the database.")

  defp public_database(create, temporary) do
    held = for {true, privilege} <- [{create, "CREATE"}, {temporary, "TEMPORARY"}], do: privilege
    privileges = Enum.join(held, " and ")

    failed(
      "publicDatabase",
      "PUBLIC holds #{privileges} on the database. Run REVOKE #{Enum.join(held, ", ")} ON " <>
        "DATABASE ... FROM PUBLIC."
    )
  end

  # The administrator's grant on every group, then the groups' members.
  defp administered(lines, query, nil), do: %{"checks" => lines} |> Map.merge(groups(query))

  defp administered(lines, query, administrator) do
    line = administrator_role(query, administrator)

    # D-170: a managing role that failed a line grants nothing, even where it could.
    if line["passed"] and Enum.all?(lines, & &1["passed"]), do: granted(query, administrator)

    Map.merge(%{"checks" => lines ++ [line]}, groups(query))
  end

  defp granted(query, administrator) do
    for [group] <- query.(groups_sql(), []) do
      _rows =
        query.(
          "GRANT #{quoted(group)} TO #{quoted(administrator)} " <>
            "WITH ADMIN TRUE, INHERIT FALSE, SET FALSE",
          []
        )
    end

    :ok
  end

  defp administrator_role(query, administrator) do
    exists? = query.("SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = $1", [administrator])
    [[managing]] = query.("SELECT current_user::text", [])

    cond do
      exists? == [] ->
        failed(
          "administratorRole",
          "The role #{administrator} does not exist. Make it, or correct the entry."
        )

      administrator == managing ->
        failed(
          "administratorRole",
          "The administrator's role is the managing role. Name your own role instead."
        )

      administrator in @providers_roles ->
        failed(
          "administratorRole",
          "#{administrator} is a role the provider gives every user it makes. Name your own " <>
            "role instead."
        )

      true ->
        passed("administratorRole", "#{administrator} may grant each schema's groups.")
    end
  end

  # The groups the managing role made and so administers: <schema>_read and <schema>_write.
  defp groups_sql do
    """
    SELECT g.rolname FROM pg_catalog.pg_roles g
    JOIN pg_catalog.pg_auth_members a ON a.roleid = g.oid AND a.admin_option
    WHERE a.member = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
      AND NOT g.rolcanlogin AND g.rolname ~ '^ehos_[a-z0-9_]+_(read|write)$'
    ORDER BY g.rolname
    """
  end

  # D-170: each group's direct members but the managing role, counted, and twenty named.
  defp groups(query) do
    groups = List.flatten(query.(groups_sql(), []))
    {listed, omitted} = Enum.split(groups, @listed_groups)

    members =
      query.(
        """
        SELECT g.rolname, m.rolname, a.admin_option, a.inherit_option, a.set_option,
          count(*) OVER (PARTITION BY g.rolname),
          row_number() OVER (PARTITION BY g.rolname ORDER BY m.rolname)
        FROM pg_catalog.pg_auth_members a
        JOIN pg_catalog.pg_roles g ON g.oid = a.roleid
        JOIN pg_catalog.pg_roles m ON m.oid = a.member
        WHERE g.rolname = ANY($1) AND m.rolname <> current_user
        """,
        [listed]
      )

    %{
      "groups" => Enum.map(listed, &group(&1, members)),
      "groupsOmitted" => length(omitted)
    }
  end

  defp group(name, members) do
    rows = for [^name | _rest] = row <- members, do: row

    %{
      "name" => name,
      "members" => rows |> Enum.map(&Enum.at(&1, 5)) |> Enum.max(fn -> 0 end),
      "listed" =>
        for [_group, role, admin, inherit, set, _count, row] <-
              Enum.sort_by(rows, &Enum.at(&1, 6)),
            row <= EhosResource.listed_members() do
          %{"role" => role, "admin" => admin, "inherit" => inherit, "set" => set}
        end
    }
  end

  @doc """
  Postgrex's options from libpq's variables: `:tls` verifies the server's certificate against
  `PGSSLROOTCERT` and checks its name, `:plain` connects without TLS. A bounded wait either way.
  """
  @spec connection(%{String.t() => String.t()}, :tls | :plain) :: keyword()
  def connection(env, tls) do
    [
      hostname: JobEnvironment.fetch!(env, "PGHOST"),
      port: env |> JobEnvironment.fetch!("PGPORT") |> String.to_integer(),
      database: JobEnvironment.fetch!(env, "PGDATABASE"),
      username: JobEnvironment.fetch!(env, "PGUSER"),
      password: JobEnvironment.fetch!(env, "PGPASSWORD"),
      ssl: ssl(env, tls),
      connect_timeout: 10_000,
      timeout: 30_000,
      pool_size: 1,
      backoff_type: :stop,
      # A server outside the installation runs with its provider's settings.
      parameters: [application_name: "ehos-resource-check", statement_timeout: "20000"]
    ]
  end

  # Postgrex adds verify_peer and the host name check for a CA file (Ehos.Repo.TLS).
  defp ssl(env, :tls), do: [cacertfile: JobEnvironment.fetch!(env, "PGSSLROOTCERT")]
  defp ssl(_env, :plain), do: false

  defp listed_version(env),
    do: env |> JobEnvironment.fetch!("EHOS_RESOURCE_VERSION") |> String.to_integer()

  defp administrator(env) do
    case Map.get(env, "EHOS_ADMINISTRATOR_ROLE", "") do
      "" -> nil
      role -> role
    end
  end

  # A role's name as an identifier: the chart lets an administrator's role hold . @ + and -.
  defp quoted(name), do: ~s|"| <> String.replace(name, ~s|"|, ~s|""|) <> ~s|"|

  defp line(true, name, message, _fix), do: passed(name, message)
  defp line(false, name, _message, fix), do: failed(name, fix)

  defp passed(name, message), do: %{"name" => name, "passed" => true, "message" => message}
  defp failed(name, message), do: %{"name" => name, "passed" => false, "message" => message}

  @doc "Whether every line of `result` passed."
  @spec fit?(result()) :: boolean()
  def fit?(%{"checks" => [_first | _rest] = lines}), do: Enum.all?(lines, & &1["passed"])
  def fit?(_result), do: false
end
