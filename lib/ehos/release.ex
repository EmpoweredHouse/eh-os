defmodule Ehos.Release do
  @moduledoc """
  Database tasks run from a release, where Mix is not available.

      $ bin/migrate                                    # what the cluster runs before start
      $ bin/ehos eval "Ehos.Release.rollback(Ehos.Repo, 20260923000000)"

  Both run in the governance role (`EHOS_ROLE=governance`), the only one with a database (D-26).
  """

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.HealthImpl

  @app :ehos

  # How long migrations wait for a database that does not answer yet: a new CloudNativePG cluster
  # takes a minute or two to accept connections (D-30). Each attempt takes at most @wait_check ms
  # plus @wait_interval ms, so the wait is at most 60 * 3 s = three minutes.
  @wait_attempts 60
  @wait_check 1_000
  @wait_interval 2_000
  # D-187: the check before an upgrade waits half as long, inside its Job's five minutes, which
  # also count the pull of the new image.
  @hook_wait_attempts 30

  @doc """
  Runs every pending migration for every repository, then registers the chart's data resources
  (`register_resources/0`), gives role bindings to production data that have no end one
  (`end_unended_production/0`), and records the version of EHOS that runs (`record_installed/0`).

  It first waits, for up to three minutes, until the database answers, so an init container that
  starts beside a new database waits for it instead of crashing into the kubelet's back-off.
  """
  @spec migrate() :: :ok
  def migrate do
    :ok = load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &migrate_when_ready/1)
    end

    :ok
  end

  defp migrate_when_ready(repo) do
    # Bounded as a whole: a query's own timeout does not cover the wait for a connection, which
    # with no database took about four seconds per attempt, not one. The real check, whatever the
    # build names as Ehos.Health: a migration waits for the database it migrates, never a mock.
    :ok =
      await(
        fn -> HealthImpl.check("SELECT 1", @wait_check, repo) end,
        @wait_attempts,
        @wait_interval
      )

    migrated = Ecto.Migrator.run(repo, :up, all: true)

    if repo == Ehos.Repo do
      :ok = register_resources()
      :ok = end_unended_production()
      :ok = record_installed()
    end

    migrated
  end

  @doc """
  Registers the data resources the chart lists, `entries`, by default as `config/runtime.exs` read
  them (`Ehos.Resources.register/1`), and prints what each
  one was. `bin/migrate` runs it after the migrations, so an installation's register follows its
  chart on every install and upgrade (D-54).

  Raises when the register refuses the list because it moves a database that resource bindings
  name, takes one outside the installation away (D-170, D-187), or marks one gone that a binding
  of an environment that is not removed names (D-192): `bin/migrate` then fails, so
  the new governance plane does not start and the one before it keeps serving. The check before
  the upgrade (`refuse_moves/1`) refuses the same list earlier, before Helm changes anything.
  """
  @spec register_resources([map()]) :: :ok
  def register_resources(
        entries \\ :ehos |> Application.fetch_env!(Ehos.Resources) |> Keyword.fetch!(:entries)
      ) do
    case Ehos.Resources.register(entries) do
      {:ok, results} ->
        for {name, result} <- results, do: Logger.info("Data resource #{name}: #{result}")
        :ok

      {:error, {:moved, names}} ->
        raise moved_message(names) <> " EHOS registered nothing."

      {:error, {:gone_bound, names}} ->
        raise gone_message(names) <> " EHOS registered nothing."
    end
  end

  @doc """
  Refuses the chart's list of data resources, `entries`, by default as `config/runtime.exs` read
  them, when it moves a database that resource bindings name or takes one outside the
  installation away (`Ehos.Resources.moves/1`, D-187), or marks one gone that a binding of an
  environment that is not removed names (`Ehos.Resources.gone_bound/1`, D-192). The chart's Job
  before an upgrade runs it,
  with the new release's image and values, against the database as the version before left it:
  it raises, and Helm then changes nothing of the release. Prints that the list moves nothing
  otherwise. It writes nothing, and records nothing.

  A database that does not answer within a minute and a half, or one with no register yet, is not
  checked: it says so, and the upgrade goes on, so an upgrade that repairs the database is not
  held by it. `bin/migrate` refuses the same list before the new governance plane starts.

      $ bin/ehos eval "Ehos.Release.refuse_moves()"
  """
  @spec refuse_moves([map()]) :: :ok
  def refuse_moves(
        entries \\ :ehos |> Application.fetch_env!(Ehos.Resources) |> Keyword.fetch!(:entries)
      ) do
    :ok = load_app()

    {:ok, checked, _apps} = Ecto.Migrator.with_repo(Ehos.Repo, &moves_when_ready(&1, entries))

    case checked do
      {:ok, [], []} ->
        IO.puts("The chart's data resources move no database that a resource binding names.")

      {:ok, [_ | _] = names, _gone} ->
        raise moved_message(names) <> " Helm changes nothing of the release."

      {:ok, [], names} ->
        raise gone_message(names) <> " Helm changes nothing of the release."

      {:unchecked, why} ->
        IO.puts(
          "The chart's data resources were not checked before the upgrade: #{why}. " <>
            "bin/migrate checks them before the new governance plane starts."
        )
    end
  end

  # D-187: only a list that moves something holds the upgrade; a database that does not answer,
  # which the upgrade may be there to repair, or holds no register yet, does not. Any other error
  # fails the check, and with it the upgrade.
  defp moves_when_ready(repo, entries) do
    with :ok <- answering(repo), do: moves(entries)
  end

  defp answering(repo) do
    await(
      fn -> HealthImpl.check("SELECT 1", @wait_check, repo) end,
      @hook_wait_attempts,
      @wait_interval
    )
  rescue
    error in RuntimeError -> {:unchecked, Exception.message(error)}
  end

  defp moves(entries) do
    {:ok, Ehos.Resources.moves(entries), Ehos.Resources.gone_bound(entries)}
  rescue
    error in DBConnection.ConnectionError ->
      {:unchecked, Exception.message(error)}

    error in Postgrex.Error ->
      if error.postgres[:code] == :undefined_table,
        do: {:unchecked, "the database holds no register yet"},
        else: reraise(error, __STACKTRACE__)
  end

  defp moved_message(names) do
    "The chart takes away, or changes the host, the port, the database or the provider of, " <>
      "#{Ehos.Resources.listed(names)}, which resource bindings name, so their workloads would " <>
      "reach a database without their schema, or none. Put each entry back as it was, and " <>
      "upgrade again."
  end

  defp gone_message(names) do
    "The chart marks #{Ehos.Resources.listed(names)} gone, which resource bindings of " <>
      "environments that are not removed name. Remove each such environment, or unbind it, " <>
      "first: its data there is kept. Then upgrade again."
  end

  @doc """
  Gives each role binding to a production environment's data that has no end the installation's
  default end, and says how many got one (`Ehos.RoleBindings.end_unended_production/0`, D-203).
  `bin/migrate` runs it after the migrations, so an upgrade does not keep a role binding that never
  ends, and a role binding that already has an end keeps it.
  """
  @spec end_unended_production() :: :ok
  def end_unended_production do
    case Ehos.RoleBindings.end_unended_production() do
      {:ok, 0} -> :ok
      {:ok, count} -> Logger.info("Role bindings to production data given an end: #{count}")
    end

    :ok
  end

  @doc """
  Records the version of EHOS that runs, and the commit it was built from, as installed now, unless
  they were recorded before (`Ehos.Installation.record_installed/0`), and says which.
  """
  @spec record_installed() :: :ok
  def record_installed do
    version = Ehos.Version.version()
    built = if commit = Ehos.Version.commit(), do: "#{version} (#{commit})", else: version

    case Ehos.Installation.record_installed() do
      {:ok, :recorded} -> Logger.info("EHOS #{built}: installed")
      {:ok, :unchanged} -> Logger.info("EHOS #{built}: already installed")
    end

    :ok
  end

  @doc false
  # Calls `check` until it returns :ok, up to `attempts` times `interval` ms apart; raises with
  # the last reason when it never does.
  @spec await((-> :ok | {:error, String.t()}), pos_integer(), non_neg_integer()) :: :ok
  def await(check, attempts, interval) do
    case check.() do
      :ok ->
        :ok

      {:error, reason} when attempts > 1 ->
        Logger.info("waiting, not ready yet: #{reason}")
        Process.sleep(interval)
        await(check, attempts - 1, interval)

      {:error, reason} ->
        raise "gave up waiting: #{reason}"
    end
  end

  @doc """
  Invites a person and prints a link that signs them in once (D-35).

      $ bin/ehos eval 'Ehos.Release.invite("ada@example.com")'

  This is how the first person gets into a new installation: nothing is mailed, so EHOS needs no
  mail server to be installed. The link expires with the magic-link lifetime, 15 minutes; after
  that, run the command again.

  When nobody is administrator of the platform yet, the person invited becomes it (D-37), and the
  command says so. Once someone is, the command only invites.
  """
  @spec invite(String.t()) :: :ok
  def invite(email) do
    :ok = load_app()
    {:ok, :ok, _} = Ecto.Migrator.with_repo(Ehos.Repo, fn _repo -> print_invitation(email) end)
    :ok
  end

  @doc false
  # Invites `email` and prints the sign-in link; raises with the reasons when the address is refused.
  @spec print_invitation(String.t()) :: :ok
  def print_invitation(email) do
    scope = Scope.release()

    if not Ehos.Text.storable?(email),
      do: refuse_unstorable(scope, "person.invite", "invite", email)

    # One transaction: a person is never made administrator without the link that lets them in,
    # and neither is without its row in the audit record (D-39).
    result =
      Audit.decide(scope, "person.invite", [details: %{"delivery" => "printed"}], fn ->
        # D-47: first, as every change to bindings takes it, so a console invitation of the same
        # address cannot deadlock with this one.
        :ok = Authority.lock_bindings()

        with {:ok, person, token} <- Accounts.invite_person(email),
             {:ok, administrator} <- Authority.bind_first_administrator(person) do
          :ok = record_first_administrator(scope, person, administrator)
          # D-131: an invitation into the installation opens the console.
          :ok = Accounts.bind_member(scope, person)

          {:ok, {person, token, administrator},
           subject_id: person.id, details: %{"email" => person.email}}
        end
      end)

    case result do
      {:ok, {person, token, administrator}} ->
        IO.puts("Invited #{person.email}. This link signs them in once, within 15 minutes:")
        IO.puts(sign_in_url(token))

        if administrator == :bound do
          IO.puts("Nobody was administrator yet: #{person.email} is ehos.administrator now.")
        end

        :ok

      {:error, :disabled} ->
        raise ArgumentError,
              "cannot invite #{inspect(email)}: they are disabled; re-enable them in the console"

      {:error, changeset} ->
        raise ArgumentError, "cannot invite #{inspect(email)}: #{inspect(errors(changeset))}"
    end
  end

  @doc """
  Removes the second factors of a person and prints a link that sets a new password, with a code
  for their first second factor (D-257).

      $ bin/ehos eval 'Ehos.Release.reset_second_factor("ada@example.com")'

  This is how a person gets back in after a lost phone when nobody else can help them: the only
  administrator of the platform, where the installation sends no mail. It works for any person
  who is not disabled, with a second factor or without one, so it also helps after a lost
  password. It ends their sessions and terminals, and their old password alone no longer signs
  them in. It mails no link and no code: EHOS tells the person of the change by email, or at their
  next sign-in where there is no mail. A console page they hold open stays open until the end its
  sign-in would have had, since the command runs apart from the governance plane (#2860).

  The person opens the link, sets a new password and is signed in. Then they add a phone, and
  enter the code in place of the link EHOS would mail. The reset link and the code work for an
  hour, an invitation link for 7 days; after that, run the command again.
  """
  @spec reset_second_factor(String.t()) :: :ok
  def reset_second_factor(email) do
    :ok = load_app()

    {:ok, :ok, _} =
      Ecto.Migrator.with_repo(Ehos.Repo, fn _repo -> print_second_factor_reset(email) end)

    :ok
  end

  @doc false
  # Removes the factors of `email` and prints the link and the code; raises when nobody has the
  # address or the person is disabled.
  @spec print_second_factor_reset(String.t()) :: :ok
  def print_second_factor_reset(email) do
    if not Ehos.Text.storable?(email),
      do: refuse_unstorable(Scope.release(), "person.second_factors_remove", "reset", email)

    case Accounts.release_second_factors(email) do
      {:ok, %{person: person, link: {kind, token}, code: {code, expires_at}}} ->
        IO.puts(
          "EHOS reset the sign-in of #{person.email}, removed their passkeys, authenticator " <>
            "apps and recovery codes, if any, and ended their sessions."
        )

        IO.puts(link_line(kind))
        IO.puts(sign_in_url(token))

        IO.puts(
          "When they set up 2FA, they enter this code in place of the link EHOS would mail. " <>
            "It works one time, until #{Calendar.strftime(expires_at, "%H:%M")} UTC:"
        )

        IO.puts(code)

      {:error, :not_found} ->
        raise ArgumentError, "nobody has the email address #{inspect(email)}"

      {:error, :disabled} ->
        raise ArgumentError,
              "cannot reset the sign-in of #{inspect(email)}: they are disabled; " <>
                "enable them in the console first"
    end
  end

  defp link_line(:reset),
    do:
      "Give them this link. It sets a new password and signs them in, one time, within " <>
        "#{Accounts.reset_validity_in_minutes()} minutes:"

  defp link_line(:invitation),
    do:
      "They have not joined yet. Give them this invitation link. It works for " <>
        "#{Accounts.invitation_validity_in_days()} days:"

  @doc """
  Says whether the key of second factors in this pod's environment is the one that this database's
  phones were added under (D-257). It changes nothing.

      $ bin/ehos eval 'Ehos.Release.check_second_factor_key()'

  It is made for `ehosctl` to run in the governance pod before and after it puts a key back
  (ehos-tools#1820), and to read what it prints, so the lines below are a contract: a change to one
  breaks an `ehosctl` that reads it. It prints exactly one of them, on a line of its own on standard
  output, and exits with status 0:

    * `second_factor_key: right` - the key reads the secret of the phone added last;
    * `second_factor_key: wrong` - it does not, so EHOS accepts no code from that phone;
    * `second_factor_key: no_phone` - nobody has a phone, so nothing shows whether the key is right.

  Log lines may stand before or after it; none starts with `second_factor_key: `. When it cannot
  tell, as when the database does not answer or the key is not one, it raises: it prints none of
  the three lines and exits with another status. It never prints the key, or the secret of a phone
  in plain text: the error for a damaged row shows the encrypted bytes it holds.

  The key is the one the pod started with. A key replaced in the Secret counts only once the pod
  has restarted: until then the command answers for the key before it.
  """
  @spec check_second_factor_key() :: :ok
  def check_second_factor_key do
    :ok = load_app()

    {:ok, checked, _apps} =
      Ecto.Migrator.with_repo(Ehos.Repo, fn _repo -> Accounts.check_second_factor_key() end)

    IO.puts("second_factor_key: #{second_factor_key_answer(checked)}")
  end

  # Written out, not made from the atoms: these words are the contract with `ehosctl`.
  defp second_factor_key_answer(:ok), do: "right"
  defp second_factor_key_answer(:wrong_key), do: "wrong"
  defp second_factor_key_answer(:none), do: "no_phone"

  # D-49: the command's argument is Elixir source, which can hold a NUL or bytes that are not UTF-8.
  # PostgreSQL would refuse either in the address's lookup and end the decision before its row, so
  # it is refused, and recorded, first, as the changeset refuses an address that is not one.
  @spec refuse_unstorable(Scope.t(), String.t(), String.t(), String.t()) :: no_return()
  defp refuse_unstorable(scope, action, verb, email) do
    _ =
      Audit.refused(scope, action, :invalid,
        details: %{"delivery" => "printed", "invalid" => ["email"]}
      )

    raise ArgumentError,
          "cannot #{verb} #{inspect(email)}: it holds a NUL or bytes that are not UTF-8"
  end

  defp record_first_administrator(scope, person, :bound) do
    _ =
      Audit.allowed!(scope, "role_binding.bind",
        subject_id: person.id,
        details: %{"role" => "ehos.administrator", "first_administrator" => true}
      )

    :ok
  end

  defp record_first_administrator(_scope, _person, :administrator_exists), do: :ok

  @doc """
  Creates an environment, `production` or `ephemeral`, writes its `EhosEnvironment`, and prints
  it.

      $ bin/ehos eval 'Ehos.Release.create_environment("production", "production")'

  The console does the same on `/installation/environments`; this is for an installer before anyone
  can sign in. It runs where the server does, in the governance pod, since it writes to the cluster
  as the server's service account (D-55, D-58).

  An ephemeral environment made here belongs to no application, and expires (D-133): after the
  installation's default, or after `hours`, within its maximum. Whoever holds
  `ehos.environment.manage` extends it and removes it, which takes it down whole.

      $ bin/ehos eval 'Ehos.Release.create_environment("uat", "ephemeral", 48)'
  """
  @spec create_environment(String.t(), String.t(), pos_integer() | nil) :: :ok
  def create_environment(name, type, hours \\ nil) do
    :ok = load_app()

    {:ok, :ok, _} =
      Ecto.Migrator.with_repo(Ehos.Repo, fn _repo -> print_environment(name, type, hours) end)

    :ok
  end

  @doc """
  Writes the `EhosEnvironment` of every environment that is not removed, and prints each one's
  result.

      $ bin/ehos eval 'Ehos.Release.write_environment_objects()'

  For an installation upgraded from before 0.3.0, whose environments have no object yet
  (`Ehos.Environments.write_objects/0`). Safe to run again. It runs in the governance pod, as
  `create_environment/2` does, and raises when any object could not be written.
  """
  @spec write_environment_objects() :: :ok
  def write_environment_objects do
    :ok = load_app()

    {:ok, :ok, _} = Ecto.Migrator.with_repo(Ehos.Repo, fn _repo -> print_objects() end)

    :ok
  end

  @doc false
  # Writes every environment's object and prints each result; raises when any failed.
  @spec print_objects() :: :ok
  def print_objects do
    results = Environments.write_objects()

    for {name, result} <- results do
      case result do
        :ok ->
          IO.puts("Wrote the object of #{name}.")

        {:error, reason} ->
          IO.puts("Could not write the object of #{name}: #{why_not(reason)}")
      end
    end

    if results == [], do: IO.puts("There are no environments.")

    case for({name, {:error, _reason}} <- results, do: name) do
      [] -> :ok
      failed -> raise "could not write the objects of #{Enum.join(failed, ", ")}"
    end
  end

  defp why_not(:name_too_long),
    do:
      "its name is longer than #{Environment.max_name_length()} characters, " <>
        "so no namespace can be made for it"

  defp why_not(:being_removed),
    do: "its object is being deleted; remove the environment again (D-58)"

  defp why_not({:cluster_refused, message}), do: message
  defp why_not(reason), do: Ehos.Cluster.describe(reason)

  @doc false
  # Creates the environment and prints it; raises with the reasons when it is refused.
  @spec print_environment(String.t(), String.t(), pos_integer() | nil) :: :ok
  def print_environment(name, type, hours \\ nil) do
    attrs = %{
      name: name,
      type: type,
      expires_in: seconds(hours)
    }

    case Ehos.EnvironmentLifecycle.create(Scope.release(), attrs) do
      {:ok, %{expires_at: %DateTime{} = expires_at} = environment} ->
        IO.puts(
          "Created the #{environment.type} environment #{environment.name}, " <>
            "expiring at #{DateTime.to_iso8601(expires_at)}."
        )

      {:ok, environment} ->
        IO.puts("Created the #{environment.type} environment #{environment.name}.")

      {:error, %Ecto.Changeset{} = changeset} ->
        raise ArgumentError,
              "cannot create environment #{inspect(name)}: #{inspect(errors(changeset))}"

      {:error, :schema_too_long} ->
        schemas = too_long_schemas(name)

        raise ArgumentError,
              "cannot create environment #{inspect(name)}: #{schemas} would be longer than " <>
                "#{Ehos.Resources.max_schema_length()} characters; name it with at most " <>
                "#{Ehos.Resources.longest_environment_name()} characters (D-63)"

      {:error, reason} ->
        raise ArgumentError, "cannot create environment #{inspect(name)}: #{reason}"
    end
  end

  defp too_long_schemas(name) do
    case Ehos.Resources.too_long_in(name) do
      [] -> "an application's schema"
      schemas -> Ehos.Resources.listed(schemas)
    end
  end

  defp seconds(nil), do: nil
  defp seconds(hours) when is_integer(hours) and hours > 0, do: hours * 3600
  defp seconds(_hours), do: :invalid

  # The console's public address, built as Phoenix builds the endpoint's own URL: `url` settings
  # first, then the HTTP listener's port when `url` names none (dev and test). The endpoint may not
  # be running here, and the Ehos boundary does not depend on EhosWeb, so neither `Endpoint.url/0`
  # nor verified routes are available. The path is the generated magic-link route
  # (`live "/people/log-in/:token"` in EhosWeb.Router); a test compares the whole link with
  # `EhosWeb.Endpoint.url/0` and follows it through the router.
  defp sign_in_url(token) do
    endpoint = Application.fetch_env!(@app, EhosWeb.Endpoint)
    url = Keyword.get(endpoint, :url, [])

    URI.to_string(%URI{
      scheme: Keyword.get(url, :scheme, "http"),
      host: Keyword.get(url, :host, "localhost"),
      port: Keyword.get(url, :port) || get_in(endpoint, [:http, :port]),
      path: "/people/log-in/#{token}"
    })
  end

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, _opts} -> message end)
  end

  @doc "Rolls `repo` back to, and including, migration `version`."
  @spec rollback(module(), integer()) :: :ok
  def rollback(repo, version) do
    :ok = load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
    :ok
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  # Fails loudly: a release task that cannot load the application must not carry on.
  defp load_app do
    # Many platforms require SSL when connecting to the database.
    {:ok, _started} = Application.ensure_all_started(:ssl)
    :ok = Application.ensure_loaded(@app)
    governance!(Application.fetch_env!(@app, :role))
  end

  @doc false
  # Every task here runs in the governance role alone: in any other runtime.exs configures no
  # database, and the repository would try a default one and fail with an error about the
  # connection rather than the role.
  @spec governance!(Ehos.Role.t()) :: :ok
  def governance!(role) do
    case role do
      :governance ->
        :ok

      role ->
        raise "database tasks run in the governance role, but this node runs as #{role}; " <>
                "set EHOS_ROLE=governance"
    end
  end
end
