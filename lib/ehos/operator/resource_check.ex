defmodule Ehos.Operator.ResourceCheck do
  @moduledoc """
  Checks a PostgreSQL database outside the installation (D-170), from the check Job in `ehos-data`
  that `Ehos.Operator.ResourceCheckJob` makes, connected as the managing role. The operator
  connects to no database and never reads the managing role's Secret: the Job mounts it.

  It checks, in this order, and stops at the first of `reachable`, `certificate`,
  `channelBinding`, `signIn` and `version` that fails, since what follows needs it:

    * `reachable`: the server answers at its host and port;
    * `certificate`: the server offers TLS, and its certificate verifies by the host's name
      against the entry's `ca` alone;
    * `channelBinding`: the managing role's sign-in is bound to the TLS channel
      (SCRAM-SHA-256-PLUS, D-240). The check tries `require` first, whatever the entry's
      `channelBinding` says. With `require`, a server that cannot bind fails the line, which says
      why and names the value that would work. With `prefer` or `disable`, the check signs in
      again with that value when `require` fails, and the line passes with a warning: whoever
      holds a certificate from the entry's `ca` on the path can take the password;
    * `signIn`: the managing role signs in;
    * `tlsRequired`: the server refuses a connection without TLS before it asks for a password.
      The probe signs in with a password of its own, never the managing role's: a server, or
      whoever answers in its place, that asks for one without TLS learns nothing. It binds
      nothing (`disable`), so that it still sees a server that asks for a password in clear;
    * `version`: PostgreSQL 16 or later, and the major version the chart lists;
    * `superuser`, `createDatabase`, `createRole`, `replication`, `bypassRls`: the managing role
      is no superuser, may not create databases, may create roles, and may neither replicate nor
      bypass row security;
    * `grantConnect`: the managing role holds `CONNECT WITH GRANT OPTION` on the database, which
      the provisioning Job grants to each role it makes (D-189);
    * `memberships`: the managing role is a member, itself or through another role, of no role
      but an `ehos_` one that it made, by the grant `CREATE ROLE` recorded alone, and that may log
      in to nothing more: not of a provider's administrator role, nor of a predefined role, nor
      of a superuser, nor of a role that may create databases or pass row security;
    * `publicDatabase`: `PUBLIC` holds no `CREATE` or `TEMPORARY` on the database;
    * `publicConnect`: `PUBLIC` holds no `CONNECT` on a database that takes connections, this one
      included, a provider's own aside: the roles EHOS makes connect through their own grant
      (D-189);
    * `administratorRole`, when the chart names one: the role exists, is not the managing role,
      is not a predefined role, and is not a role a provider gives every user.

  Where every line it ran passes, the `administratorRole`'s too, it grants each group of a schema
  in this database that its owner role owns, which the managing role administers, to that role
  again, `WITH ADMIN TRUE, INHERIT FALSE, SET FALSE`, so a role named after the group was made gets
  the grant. And it takes back, from every other
  role, a group the managing role granted it with `ADMIN OPTION`, with `CASCADE`, so a role that
  is no longer the `administratorRole` loses each group and what it granted with it (D-187);
  without an `administratorRole`, from every role. The operator adds a line of its own
  afterwards, `overlap` (`Ehos.Operator.ResourceController`), which this grant does not wait for.
  Then it reads the direct members of each group the managing role administers on the server, a
  schema in another database or none included, but the managing role: how many, and up to twenty,
  each with what it may do with the group, whoever granted it.

  The result also says what the check signed in with (`signed_in_with/2`): the CA's SHA-256 and
  the managing role, which the provisioning Job holds itself to (#1720).

  It prints the result as one line of JSON after `marker/0`, which the operator reads from the
  pod's log; a check that fails is a result, and the Job succeeds. It raises only when it cannot
  finish, which the operator reports as a check that did not run.

      $ bin/ehos eval "Ehos.Operator.ResourceCheck.run()"

  It reads libpq's variables, `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`,
  `PGSSLROOTCERT` and `PGCHANNELBINDING`, and `EHOS_RESOURCE_VERSION` and
  `EHOS_ADMINISTRATOR_ROLE`, through `Ehos.Operator.JobEnvironment`.
  """

  alias Ehos.Cluster.V1Alpha1.EhosResource
  alias Ehos.Operator.JobEnvironment

  @marker "ehos-resource-check "
  @minimum_version 16

  # D-240: a server on the path chooses what it answers, and can make the check advise a lower
  # value to take the password.
  @check_the_server "Lower it only for a server you know cannot bind, such as one whose " <>
                      "provider says so, or one you know is behind a proxy that ends TLS."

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

  @typedoc """
  The CA a Job verifies the server against, read once from `PGSSLROOTCERT` (#1747): the SHA-256
  of the file, which the check reports, and the certificates it holds, which every connection is
  given, so a file that changes meanwhile is not read again.
  """
  @type ca :: %{digest: String.t(), certificates: [binary()]}

  @doc """
  Reads the CA at `PGSSLROOTCERT` once. A file that holds no certificate, or that is not PEM,
  gives none, and `reached/1` then fails the `certificate` line before it connects.
  """
  @spec ca(%{optional(String.t()) => String.t()}) :: ca()
  # sobelow_skip ["Traversal.FileModule"]
  # The path is the Job's PGSSLROOTCERT, which EHOS's code sets and admission holds to one value.
  def ca(env) do
    pem = env |> JobEnvironment.fetch!("PGSSLROOTCERT") |> File.read!()

    %{
      digest: :sha256 |> :crypto.hash(pem) |> Base.encode16(case: :lower),
      certificates: certificates(pem)
    }
  end

  # :public_key raises a FunctionClauseError or a MatchError, among others, on a PEM it cannot
  # split; the chart takes any text as an entry's ca.
  defp certificates(pem) do
    for {:Certificate, der, :not_encrypted} <- :public_key.pem_decode(pem), do: der
  rescue
    _not_pem -> []
  end

  @doc """
  What a Job signs in with, from its variables and the CA it read (`ca/1`): the SHA-256 of the CA
  it verifies the server against and the managing role (`PGUSER`). The check reports it, and the
  provisioning Job refuses to sign in with another (`Ehos.Operator.Provision`, #1720): a CA or a
  role that no check has seen is not used.
  """
  @spec signed_in_with(%{optional(String.t()) => String.t()}, ca()) :: %{
          String.t() => String.t()
        }
  def signed_in_with(env, ca),
    do: %{"caDigest" => ca.digest, "role" => JobEnvironment.fetch!(env, "PGUSER")}

  @doc "The line of the log that holds `result`, which the operator reads."
  @spec printed(result()) :: String.t()
  def printed(result), do: @marker <> Jason.encode!(result)

  defp check(env) do
    # #1720, #1747: read once, before the connections, which are given what was read: the CA
    # reported is the one the server was verified against.
    ca = ca(env)

    with {:ok, lines, binding} <- signed_in(env, ca),
         {:ok, conn} <-
           Postgrex.start_link(Keyword.put(connection(env, ca), :channel_binding, binding)) do
      {:ok, result} =
        Postgrex.transaction(conn, fn conn ->
          checked(
            fn sql, params -> Postgrex.query!(conn, sql, params).rows end,
            listed_version(env),
            administrator(env),
            lines
          )
        end)

      Map.put(result, "checkedWith", signed_in_with(env, ca))
    else
      {:failed, lines} -> %{"checks" => lines}
    end
  end

  # The first five lines: each opens a connection of its own, which says why it failed where a
  # pool would not. D-240: require first, whatever the entry says; the entry's lower value only
  # once the server refused to bind. The channel binding the managing role signed in with is the
  # pool's.
  defp signed_in(env, ca) do
    entry = Ehos.ChannelBinding.from_env!(env, "PGCHANNELBINDING")
    options = connection(env, ca)

    with {:ok, binding, line} <- bound(options, entry) do
      lines = [
        passed("reachable", "The server answers at #{env["PGHOST"]}:#{env["PGPORT"]}."),
        passed("certificate", "Its certificate verifies by name against the entry's ca."),
        line,
        passed("signIn", "The managing role signs in.")
      ]

      {:ok, lines ++ [plain(env)], binding}
    end
  end

  defp bound(options, entry) do
    case reached(Keyword.put(options, :channel_binding, :require)) do
      :ok ->
        {:ok, :require, channel_binding_line(entry, :bound)}

      {:failed, [_reachable, _certificate, %{"name" => "channelBinding"}]}
      when entry != :require ->
        lowered(options, entry)

      {:failed, _lines} = failed ->
        failed
    end
  end

  # The entry's own value, which the administrator chose for a server that cannot bind.
  defp lowered(options, entry) do
    with :ok <- reached(Keyword.put(options, :channel_binding, entry)),
         do: {:ok, entry, channel_binding_line(entry, :refused)}
  end

  @doc """
  The `channelBinding` line of a sign-in that passed: at `require` (`:bound`), or at the entry's
  lower value after the server refused to bind at `require` (`:refused`). An entry at `prefer` or
  `disable` passes with a warning, which says what a holder of the entry's `ca` on the path can
  do, and what to do.

      iex> Ehos.Operator.ResourceCheck.channel_binding_line(:require, :bound)["passed"]
      true
  """
  @spec channel_binding_line(Ehos.ChannelBinding.t(), :bound | :refused) :: line()
  def channel_binding_line(:require, :bound),
    do: passed("channelBinding", "The managing role's sign-in is bound to the TLS channel.")

  def channel_binding_line(entry, :bound) do
    passed(
      "channelBinding",
      "The server binds the sign-in to the TLS channel, but the entry sets channelBinding to " <>
        "#{entry}. Set it to require. " <> lowered_risk()
    )
  end

  def channel_binding_line(entry, :refused) do
    passed(
      "channelBinding",
      "The server does not bind the sign-in to the TLS channel, and the entry sets " <>
        "channelBinding to #{entry}. " <> lowered_risk()
    )
  end

  defp lowered_risk do
    "Whoever holds a certificate from the entry's ca on the path can take the managing role's " <>
      "password, or pass its sign-in on. If the path may have been held, rotate the password."
  end

  @doc """
  Opens one connection with `options` (`connection/2`) and closes it: `:ok`, or the lines
  `failed_connection/1` gives for why it failed. The provisioning Job (`Ehos.Operator.Provision`)
  asks the same before it changes anything, at the entry's channel binding.

  Postgrex's pool keeps a failed connection's reason to its log; the protocol's own connect, which
  the pool calls, returns it. Postgrex hides that module from its docs, so a Postgrex upgrade may
  change it: this module's tests of each failure, and the cluster test, show it.
  """
  @spec reached(keyword()) :: :ok | {:failed, [line()]}
  def reached(options) do
    if no_certificate?(options[:ssl]), do: no_certificate(), else: answered(options)
  end

  defp no_certificate?(ssl) when is_list(ssl), do: Keyword.get(ssl, :cacerts) == []
  defp no_certificate?(_ssl), do: false

  # A CA with no certificate is refused before any connection, whatever TLS would do with none.
  defp no_certificate,
    do:
      {:failed,
       [
         failed(
           "certificate",
           "The entry's ca holds no certificate in PEM. Correct the ca of its entry."
         )
       ]}

  defp answered(options) do
    case connected(options) do
      {:ok, state} ->
        disconnected(state)
        :ok

      {:error, error} ->
        {:failed, failed_connection(error)}
    end
  end

  # D-170: the server refuses a connection without TLS, which a managed instance's pg_hba does.
  # The probe sends a password of its own: whoever answers without TLS may ask for one in clear.
  defp plain(env) do
    decoy = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    env
    |> Map.put("PGPASSWORD", decoy)
    |> connection(:plain)
    |> connected()
    |> plain_line()
  end

  @doc """
  The `tlsRequired` line, from what a connection without TLS, with a password that is not the
  managing role's, came to. It passes only when the server refused it before any password, as
  `pg_hba` does, in PostgreSQL's `ClientAuthentication`. A server that asked for a password,
  refused it (`28P01`, or `28000` from LDAP, PAM or RADIUS, in `auth_failed`) or let it in fails,
  and so does one that answered otherwise, since the line is then not shown.

      iex> Ehos.Operator.ResourceCheck.plain_line({:error, %Postgrex.Error{postgres: %{code: :invalid_password, message: "password authentication failed"}}})["passed"]
      false
  """
  @spec plain_line({:ok, term()} | {:error, Exception.t()}) :: line()
  def plain_line({:error, %Postgrex.Error{postgres: %{code: :invalid_password}}}),
    do: plain_taken()

  # pg_hba's refusal, a reject line or none that matches, comes from PostgreSQL's
  # ClientAuthentication before any password; a refused password comes from auth_failed, whatever
  # the method and the server's language.
  def plain_line({:error, %Postgrex.Error{postgres: %{routine: "ClientAuthentication"}}}),
    do: passed("tlsRequired", "The server refuses a connection without TLS.")

  def plain_line({:error, error}) do
    failed(
      "tlsRequired",
      "The server did not show that it refuses a connection without TLS: " <>
        "#{Exception.message(error)}. Check again once it answers."
    )
  end

  def plain_line({:ok, state}) do
    disconnected(state)
    plain_taken()
  end

  defp plain_taken,
    do:
      failed(
        "tlsRequired",
        "The server asks for a password without TLS. Make its pg_hba refuse a connection " <>
          "without TLS."
      )

  # Postgrex.Protocol's connect: an error that is not one of its results, a raise or a clause
  # that does not match after a Postgrex upgrade, is reported by its kind alone, never with the
  # options, which hold a password.
  defp connected(options) do
    Postgrex.Protocol.connect([types: Postgrex.DefaultTypes] ++ options)
  rescue
    error ->
      {:error, %RuntimeError{message: "Postgrex failed with " <> inspect(error.__struct__)}}
  end

  defp disconnected(state) do
    _done = Postgrex.Protocol.disconnect(%RuntimeError{message: "checked"}, state)
    :ok
  rescue
    _error -> :ok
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
    do: [unreachable(error)]

  # Postgrex says "ssl connect" for the TLS handshake alone; every other ssl action fails after
  # it, once the certificate verified, while the connection is set up: the sign-in, mostly.
  def failed_connection(%DBConnection.ConnectionError{message: "ssl connect" <> _rest} = error) do
    [
      passed("reachable", "The server answers."),
      failed(
        "certificate",
        "The server's certificate does not verify against the entry's ca, for its host's " <>
          "name: #{Exception.message(error)}. Correct the ca or the host of its entry."
      )
    ]
  end

  def failed_connection(%DBConnection.ConnectionError{message: "ssl " <> _rest} = error) do
    [
      passed("reachable", "The server answers."),
      passed("certificate", "Its certificate verifies by name against the entry's ca."),
      failed(
        "signIn",
        "The server closed the connection during the sign-in: #{Exception.message(error)}. " <>
          "Read the server's log for why it ended the sign-in."
      )
    ]
  end

  def failed_connection(%Postgrex.Error{postgres: nil, message: "ssl not available"}) do
    [
      passed("reachable", "The server answers."),
      failed("certificate", "The server does not offer TLS. Turn on TLS on the server.")
    ]
  end

  # D-240: Postgrex 0.23's refusals at require, before it sends a password. Each says why the
  # server cannot bind the sign-in, and which value of the entry would work. A server on the path
  # chooses what it answers, so the advice to lower the value says to check the server first.
  def failed_connection(
        %Postgrex.Error{postgres: nil, message: "channel binding is required" <> _} = error
      ),
      do: binding_refused(Exception.message(error))

  # A server that supports binding but sees another TLS channel than the client's, behind a proxy
  # that ends TLS: PostgreSQL's SCRAM exchange refuses the binding with 28000, whatever its
  # language. In these two routines, 28000 is raised for the binding alone (auth-scram.c).
  def failed_connection(%Postgrex.Error{
        postgres: %{code: :invalid_authorization_specification, routine: routine}
      })
      when routine in ["read_client_first_message", "read_client_final_message"],
      do:
        channel_binding_failed(
          "The server refuses the binding of the sign-in, as behind a proxy that ends TLS. " <>
            "Set the entry's channelBinding to disable."
        )

  def failed_connection(%Postgrex.Error{postgres: %{message: message}}) do
    [
      passed("reachable", "The server answers."),
      passed("certificate", "Its certificate verifies by name against the entry's ca."),
      failed(
        "signIn",
        "The server refuses the managing role: #{message}. Correct the password in its " <>
          "managingRoleSecret, or the role's rights."
      )
    ]
  end

  def failed_connection(error),
    do: [unreachable(error)]

  defp binding_refused("channel binding is required but the server did not use it"),
    do:
      channel_binding_failed(
        "The server asks for the password in clear or as md5, or signs the role in unproved. " <>
          "Store the managing role's password as SCRAM-SHA-256, or set the entry's " <>
          "channelBinding to prefer."
      )

  defp binding_refused(
         "channel binding is required but the server certificate has no usable hash"
       ),
       do:
         channel_binding_failed(
           "The server's certificate has no hash to bind the sign-in to, as with an Ed25519 key. " <>
             "Give the server an RSA or ECDSA certificate, or set the entry's channelBinding to " <>
             "prefer."
         )

  defp binding_refused(_not_offered),
    do:
      channel_binding_failed(
        "The server does not offer a bound sign-in, SCRAM-SHA-256-PLUS. Set the entry's " <>
          "channelBinding to prefer, or to disable behind a proxy that ends TLS."
      )

  defp channel_binding_failed(message) do
    [
      passed("reachable", "The server answers."),
      passed("certificate", "Its certificate verifies by name against the entry's ca."),
      failed("channelBinding", message <> " " <> @check_the_server)
    ]
  end

  # #1737: each failed line says what to do, as the administrator's troubleshooting table does.
  defp unreachable(error),
    do:
      failed(
        "reachable",
        "The server does not answer: #{Exception.message(error)}. Check the host, the port " <>
          "and the address ranges of its entry."
      )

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
        failed(
          "version",
          "The server runs PostgreSQL #{major}; EHOS needs 16 or later. Upgrade the server."
        )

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
    [[superuser, create_database, create_role, replication, bypass_rls]] =
      query.(
        "SELECT rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls " <>
          "FROM pg_catalog.pg_roles WHERE rolname = current_user",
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
      # #1553: D-170's managing role has CREATEROLE and nothing else.
      line(
        not replication,
        "replication",
        "The managing role may not replicate.",
        "The managing role may replicate. Run ALTER ROLE with NOREPLICATION for it."
      ),
      line(
        not bypass_rls,
        "bypassRls",
        "The managing role may not bypass row security.",
        "The managing role may bypass row security. Run ALTER ROLE with NOBYPASSRLS for it."
      ),
      grant_connect(query),
      memberships(query)
    ]
  end

  # D-189: the provisioning Job grants CONNECT on the database to each role it makes, which a GRANT
  # without the grant option would only warn about.
  defp grant_connect(query) do
    [[granted]] =
      query.(
        "SELECT has_database_privilege(current_user, current_database(), " <>
          "'CONNECT WITH GRANT OPTION')",
        []
      )

    line(
      granted,
      "grantConnect",
      "The managing role may grant CONNECT on the database.",
      "The managing role may not grant CONNECT on the database. As the owner of the database, " <>
        "run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION."
    )
  end

  defp superuser_fix,
    do: "The managing role is a superuser. Give EHOS a role of its own that is not one."

  # D-170: a member, itself or through another role, of no role but those it made, which EHOS
  # names ehos_. `\_` matches the underscore alone. #1667: a role it made is one whose grant
  # CREATE ROLE recorded, as the provisioning Job's claim asks (Ehos.Operator.Provision): ADMIN
  # alone, from the bootstrap superuser, oid 10, which only a superuser can record as a grant's
  # grantor. A role another role made and granted it, its name ehos_ too, and any other grant of
  # a role it made, which would let it act as that role, fail the line.
  defp memberships(query) do
    rows =
      query.(
        """
        WITH RECURSIVE me AS (
          SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user
        ), held(oid) AS (
          SELECT roleid FROM pg_catalog.pg_auth_members WHERE member = (SELECT oid FROM me)
          UNION
          SELECT a.roleid FROM pg_catalog.pg_auth_members a JOIN held ON a.member = held.oid
        )
        SELECT r.rolname, made.roleid IS NOT NULL
        FROM held JOIN pg_catalog.pg_roles r ON r.oid = held.oid
        LEFT JOIN pg_catalog.pg_auth_members made ON made.roleid = r.oid
          AND made.member = (SELECT oid FROM me) AND made.grantor = 10 AND made.admin_option
          AND r.rolname LIKE 'ehos\\_%'
        WHERE r.rolname NOT LIKE 'ehos\\_%' OR r.rolsuper OR r.rolcreatedb OR r.rolbypassrls
          OR r.rolreplication OR made.roleid IS NULL
          OR EXISTS (
            SELECT FROM pg_catalog.pg_auth_members a
            WHERE a.roleid = r.oid AND a.member = (SELECT oid FROM me)
              AND (a.grantor <> 10 OR NOT a.admin_option OR a.inherit_option OR a.set_option)
          )
        ORDER BY r.rolname
        """,
        []
      )

    {own, others} = Enum.split_with(rows, fn [_role, made] -> made end)

    case {Enum.map(own, &hd/1), Enum.map(others, &hd/1)} do
      {[], []} ->
        passed("memberships", "The managing role is a member of no role but EHOS's own.")

      {[], roles} ->
        failed("memberships", "The managing role is a member of #{held(roles)}.")

      {made, []} ->
        failed("memberships", made_grants(made))

      {made, roles} ->
        failed(
          "memberships",
          "The managing role is a member of #{held(roles)}. " <> made_grants(made)
        )
    end
  end

  # #1667: a role the managing role made, held by more than CREATE ROLE's grant, or given more
  # than a role of EHOS's needs. Revoking that grant whole would take the managing role's ADMIN
  # OPTION too, which EHOS needs to provision there.
  defp made_grants(made),
    do:
      "The managing role made #{Enum.join(made, ", ")}, and holds each by another grant than " <>
        "CREATE ROLE's, or with INHERIT or SET, or a role has more rights than EHOS gives. " <>
        "Revoke each other grant, and the INHERIT and SET options, as their grantor, or as the " <>
        "managing role for a grant it made itself; keep the ADMIN OPTION. Undo with ALTER ROLE " <>
        "what was given to the role. " <>
        "\\drg in psql lists each grant with its grantor."

  # #1716: the line goes to every reader of the resource, and a role of the company's own can be
  # a person's, whose name on Cloud SQL is their address. It names only PostgreSQL's, a
  # provider's and EHOS's own roles, and counts the others.
  defp held(roles) do
    {named, others} =
      Enum.split_with(roles, fn role ->
        String.starts_with?(role, ["pg_", "ehos_"]) or role in @providers_roles
      end)

    case {named, length(others)} do
      {named, 0} ->
        Enum.join(named, ", ") <> ". Revoke each from it"

      {[], count} ->
        "#{roles(count)} of your own. Revoke each from it. \\du in psql lists them"

      {named, count} ->
        "#{Enum.join(named, ", ")} and #{roles(count)} of your own. Revoke each from it. " <>
          "\\du in psql lists them"
    end
  end

  defp roles(1), do: "1 role"
  defp roles(count), do: "#{count} roles"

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
          "AND NOT (datname = ANY($1)) " <>
          "AND has_database_privilege('public', oid, 'CONNECT') ORDER BY datname",
        [@providers_databases]
      )

    [
      public_database(create, temporary),
      case List.flatten(others) do
        [] ->
          passed("publicConnect", "PUBLIC may connect to no database.")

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
  defp administered(lines, query, nil) do
    if Enum.all?(lines, & &1["passed"]), do: taken_back(query, nil)
    Map.merge(%{"checks" => lines}, groups(query))
  end

  defp administered(lines, query, administrator) do
    line = administrator_role(query, administrator)

    # D-170: a managing role that failed a line grants nothing, even where it could; D-187: nor
    # takes anything back, so a mistyped role does not cost the one before its grants.
    if line["passed"] and Enum.all?(lines, & &1["passed"]) do
      :ok = granted(query, administrator)
      taken_back(query, administrator)
    end

    Map.merge(%{"checks" => lines ++ [line]}, groups(query))
  end

  # D-187: a role the managing role granted a group WITH ADMIN, which is not the administrator's
  # now, loses it, and with CASCADE every grant of the group it made with it.
  defp taken_back(query, administrator),
    do: taken_back(query, List.flatten(query.(database_groups_sql(), [])), administrator)

  @doc """
  Takes `groups` back, with `query` run as the managing role, from every role the managing role
  granted one of them `WITH ADMIN`, but `administrator` (nil: none is kept), with every grant of
  the group that role made (`CASCADE`). The hourly check keeps the `administratorRole` the chart
  names (D-187); the provisioning Job keeps none when it makes a schema again over kept groups,
  and grants them to it again after (#1708).
  """
  @spec taken_back(query(), [String.t()], String.t() | nil) :: :ok
  def taken_back(query, groups, administrator) do
    former =
      query.(
        """
        SELECT g.rolname, m.rolname FROM pg_catalog.pg_auth_members a
        JOIN pg_catalog.pg_roles g ON g.oid = a.roleid
        JOIN pg_catalog.pg_roles m ON m.oid = a.member
        WHERE g.rolname = ANY($1) AND a.admin_option
          AND a.grantor = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
          AND m.rolname <> current_user AND m.rolname IS DISTINCT FROM $2::text
        ORDER BY 1, 2
        """,
        [groups, administrator]
      )

    for [group, member] <- former do
      _rows =
        query.(
          "REVOKE #{quoted(group)} FROM #{quoted(member)} GRANTED BY CURRENT_USER CASCADE",
          []
        )
    end

    :ok
  end

  defp granted(query, administrator) do
    for [group] <- query.(database_groups_sql(), []) do
      _rows =
        query.(
          "GRANT #{quoted(group)} TO #{quoted(administrator)} " <>
            "WITH ADMIN TRUE, INHERIT FALSE, SET FALSE",
          []
        )
    end

    :ok
  end

  # D-170: no line names the role, which can be a person's address: the status's lines go to
  # every reader of a resource, its groups' members only to whoever manages resources.
  defp administrator_role(query, administrator) do
    exists? = query.("SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = $1", [administrator])
    [[managing]] = query.("SELECT current_user::text", [])

    cond do
      exists? == [] ->
        failed(
          "administratorRole",
          "The administrator's role does not exist. Make it, or correct the entry."
        )

      administrator == managing ->
        failed(
          "administratorRole",
          "The administrator's role is the managing role. Name your own role instead."
        )

      String.starts_with?(administrator, "pg_") ->
        failed(
          "administratorRole",
          "The administrator's role is one of PostgreSQL's own roles. Name your own role " <>
            "instead."
        )

      administrator in @providers_roles ->
        failed(
          "administratorRole",
          "The administrator's role is a role the provider gives every user it makes. Name " <>
            "your own role instead."
        )

      true ->
        passed("administratorRole", "The administrator's role may grant each schema's groups.")
    end
  end

  # D-187: the groups of this database's schemas alone. Roles are the server's, so another entry
  # with the same managing role on another database of the server keeps its own administrator. A
  # schema counts only when its owner role owns it, which provisioning makes so: a role that may
  # create schemas here cannot make another database's groups this one's by a schema's name.
  defp database_groups_sql do
    """
    SELECT g.rolname FROM pg_catalog.pg_roles g
    JOIN pg_catalog.pg_auth_members a ON a.roleid = g.oid AND a.admin_option
    WHERE a.member = (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user)
      AND NOT g.rolcanlogin AND g.rolname ~ '^ehos_[a-z0-9_]+_(read|write)$'
      AND EXISTS (
        SELECT FROM pg_catalog.pg_namespace n
        JOIN pg_catalog.pg_roles o ON o.oid = n.nspowner
        WHERE n.nspname = regexp_replace(g.rolname, '_(read|write)$', '')
          AND o.rolname = regexp_replace(g.rolname, '_(read|write)$', '_owner')
      )
    ORDER BY g.rolname
    """
  end

  # The groups the managing role administers: <schema>_read and <schema>_write.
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

    # PostgreSQL 16 keeps a grant for each grantor: a member is counted once, with every option
    # any grant gives it, and only twenty of each group leave the server.
    members =
      query.(
        """
        SELECT group_name, member_name, may_admin, may_inherit, may_set, counted, place
        FROM (
          SELECT g.rolname AS group_name, m.rolname AS member_name,
            bool_or(a.admin_option) AS may_admin, bool_or(a.inherit_option) AS may_inherit,
            bool_or(a.set_option) AS may_set,
            count(*) OVER (PARTITION BY g.rolname) AS counted,
            row_number() OVER (PARTITION BY g.rolname ORDER BY m.rolname) AS place
          FROM pg_catalog.pg_auth_members a
          JOIN pg_catalog.pg_roles g ON g.oid = a.roleid
          JOIN pg_catalog.pg_roles m ON m.oid = a.member
          WHERE g.rolname = ANY($1) AND m.rolname <> current_user
          GROUP BY g.rolname, m.rolname
        ) grants
        WHERE place <= $2
        """,
        [listed, EhosResource.listed_members()]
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
        for [_group, role, admin, inherit, set, _count, _position] <-
              Enum.sort_by(rows, &Enum.at(&1, 6)) do
          %{"role" => role, "admin" => admin, "inherit" => inherit, "set" => set}
        end
    }
  end

  @doc """
  Postgrex's options from libpq's variables: with a `ca/1`, it verifies the server's certificate
  against the certificates read from `PGSSLROOTCERT`, never the file again, checks its name, and
  binds the login as `PGCHANNELBINDING` says (`Ehos.ChannelBinding`, D-240); `:plain` connects
  without TLS and binds nothing. A bounded wait either way.
  """
  @spec connection(%{String.t() => String.t()}, ca() | :plain) :: keyword()
  def connection(env, tls) do
    [
      hostname: JobEnvironment.fetch!(env, "PGHOST"),
      port: env |> JobEnvironment.fetch!("PGPORT") |> String.to_integer(),
      database: JobEnvironment.fetch!(env, "PGDATABASE"),
      username: JobEnvironment.fetch!(env, "PGUSER"),
      password: JobEnvironment.fetch!(env, "PGPASSWORD"),
      ssl: ssl(env, tls),
      channel_binding: channel_binding(env, tls),
      connect_timeout: 10_000,
      timeout: 30_000,
      pool_size: 1,
      backoff_type: :stop,
      # #3085: the first query waits for the first connection, as the grants Job's does.
      queue_target: 30_000,
      queue_interval: 30_000,
      # A server outside the installation runs with its provider's settings.
      parameters: [application_name: "ehos-resource-check", statement_timeout: "20000"]
    ]
  end

  # Postgrex adds verify_peer and the host name check to the CA's certificates, as it does to a CA
  # file (Ehos.Repo.TLS).
  defp ssl(_env, %{certificates: certificates}), do: [cacerts: certificates]
  defp ssl(_env, :plain), do: false

  # D-240: the entry's value; the probe without TLS has no channel to bind, and must see a server
  # that asks for its password in clear.
  defp channel_binding(env, %{certificates: _certificates}),
    do: Ehos.ChannelBinding.from_env!(env, "PGCHANNELBINDING")

  defp channel_binding(_env, :plain), do: :disable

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

  @doc """
  Whether every line of `result` passed: a result with no line is not fit, since nothing was
  checked.
  """
  @spec fit?(result()) :: boolean()
  def fit?(%{"checks" => [_first | _rest] = lines}), do: Enum.all?(lines, & &1["passed"])
  def fit?(_result), do: false
end
