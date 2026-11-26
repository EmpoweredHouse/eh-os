defmodule Ehos.Resources do
  @moduledoc """
  Keeps the register of resources, and which of them satisfies a need in each environment
  (D-54, D-57).

  A resource is registered from the chart's list when EHOS is installed or upgraded
  (`register/1`, run by `bin/migrate`): each managed PostgreSQL instance in `ehos-data`, and each
  PostgreSQL database outside the installation, with where it is (D-170).
  A person holding `ehos.resource.manage` then sets, once, whether it serves production
  environments or non-production ones (`classify/3`), and a resource whose class is not set is
  bound nowhere.

  A binding says which resource satisfies a kind of need in an environment: its default
  (`bind_default/3`), or one application's own there (`bind_application/4`), which overrides the
  default and carries the schema's name, `ehos_<application>_<environment>`. A binding
  across the line between the two classes, a production environment to a non-production resource
  or the reverse, is refused. So is an application's binding whose schema's name another binding
  has or that is longer than 57 characters, and an application's first binding when its schema
  would be longer than 57 characters in another environment there is. A name PostgreSQL reserves
  (`pg_…`, `information_schema`) is refused too, though the prefix means none can be derived any
  more: the check stays in case the name's form changes. Once a deployment has used a binding it
  does not move. Every one of these is a decision, recorded allowed or refused.

  `resolve/4` answers which resource, and which schema, a deployment's need would get. An
  application served by the environment's default has no binding of its own until its first
  deployment, which inserts it with the schema's name: the unique index on that name is
  what keeps two applications, `a-b` in `c` and `a` in `b-c`, from sharing `ehos_a_b_c`.

  An environment is checked from the other side: `too_long_in/1` names the applications with a
  binding of their own whose schema would not fit in it, which
  `Ehos.EnvironmentLifecycle.create/2` refuses.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.Repo
    ],
    exports: [Binding, Check, Resource]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template, TemplateBinding, Templates}
  alias Ehos.Repo
  alias Ehos.Resources.{Binding, Check, Cluster, Resource}

  @manage Authority.capability!("ehos.resource.manage")

  # The kinds of resource there are, and the providers of each.
  @kinds %{"postgres" => ["cloudnativepg", "external"]}

  # D-149: how many connections people's database sessions may take on an instance, the chart's
  # default, for a list from before the chart passed it on.
  @session_connections 10

  # A CloudNativePG Cluster's name, which its Services and pods extend.
  @max_name_length 50

  # PostgreSQL's 63 less `_owner`, the longer of the two roles' suffixes (D-54).
  @max_schema_length 57

  # What every schema EHOS makes, and so every role, starts with (D-63): roles are the whole
  # instance's, and the prefix tells EHOS's from others'.
  @schema_prefix "ehos_"

  # What an application's and an environment's names may take together in a schema's name: 57 less
  # the prefix and the `_` between them. `-` is written as `_`, which keeps the length.
  @room @max_schema_length - String.length(@schema_prefix) - 1

  # The most names a refusal's details or message lists; it says how many there are in all.
  @max_listed 10

  # An arbitrary key for PostgreSQL's advisory lock: "EHRS" in ASCII. Two governance pods started
  # together register the chart's list one after the other.
  @register_lock 0x45485253

  # What a resource's location is made of (D-170). Only an `external` one has it.
  @location [:host, :port, :database]

  # What the chart gives a resource, which a registration keeps up to date.
  @registered [:kind, :provider, :version, :session_connections, :gone | @location]

  # A lowercase DNS name with a dot, whose last label starts with a letter, so not an address. One
  # trailing dot is kept as the chart gives it: Cloud SQL's certificate names the instance with it,
  # and TLS matches the name only in that form (#1774).
  @host ~r/\A([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z]([-a-z0-9]{0,61}[a-z0-9])?\.?\z/

  @typedoc """
  A resource as the chart lists it. `host`, `port` and `database` are an `external` one's, and nil
  for an instance in `ehos-data`. `gone` is true where the administrator marked a database outside
  the installation gone for good (D-192), and false, or not given, otherwise.
  """
  @type entry :: %{
          optional(:gone) => boolean(),
          name: String.t(),
          kind: String.t(),
          provider: String.t(),
          version: pos_integer(),
          host: String.t() | nil,
          port: 1..65_535 | nil,
          database: String.t() | nil,
          session_connections: non_neg_integer()
        }

  @typedoc """
  Why the chart's list was not registered: it moved these resources, which resource bindings
  name, to another `host`, `port` or `database` (D-170); or it marked these gone, which a binding
  of an environment that is not removed names (D-192).
  """
  @type register_refusal :: {:moved, [String.t()]} | {:gone_bound, [String.t()]}

  @typedoc "Why a decision about a resource or a binding was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :invalid
          | :already_set
          | :not_classified
          | :not_listed
          | :gone
          | :across_the_line
          | :used
          | :schema_taken
          | :schema_too_long
          | :schema_too_long_elsewhere
          | :schema_reserved
          | :not_its_environment
          | :not_outside
          | :deploying

  @typedoc "Why a need cannot be bound, as `resolve/4` answers it."
  @type unresolved ::
          :unbound
          | {:across_the_line, Resource.t()}
          | {:version, Resource.t()}
          | {:not_listed, Resource.t()}
          | {:schema_taken, String.t()}
          | {:schema_too_long, String.t()}
          | {:schema_too_long_elsewhere, environments :: [String.t()]}
          | {:schema_reserved, String.t()}

  @doc "The longest name a resource may have."
  @spec max_name_length() :: pos_integer()
  def max_name_length, do: @max_name_length

  @doc "The longest name an application's schema may have (D-54)."
  @spec max_schema_length() :: pos_integer()
  def max_schema_length, do: @max_schema_length

  @doc """
  `:ok` when `scope` may classify resources and bind them, asked before a resource or an
  application is looked up by a name the caller gave, so a caller who may not learns nothing of
  which names exist; otherwise the refusal is recorded as `action`, with what the caller gave as
  `details` (D-46), and `{:error, :forbidden}`. The decision asks again.
  """
  @spec may_manage(Scope.t() | nil, Audit.action(), map()) :: :ok | {:error, :forbidden}
  def may_manage(scope, action, details) do
    if manage?(scope) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :forbidden,
          capability: @manage,
          details: Environments.given(details)
        )

      {:error, :forbidden}
    end
  end

  @doc "Whether `scope`'s person may classify resources and bind them."
  @spec manage?(Scope.t() | nil) :: boolean()
  def manage?(%Scope{person: person}), do: Authority.allowed?(person, @manage, :platform)
  def manage?(nil), do: false

  @doc """
  The schema an application gets in an environment, and the prefix of its two roles' names:
  `ehos_<application>_<environment>`, with `-` written as `_` (D-54, D-63). The `EhosDeployment`
  definition and the operator check a deployment's schema against the same form.

      iex> Ehos.Resources.schema_name("ledger", "production-eu")
      "ehos_ledger_production_eu"
  """
  @spec schema_name(String.t(), String.t()) :: String.t()
  def schema_name(application, environment),
    do: String.replace(@schema_prefix <> application <> "_" <> environment, "-", "_")

  @doc """
  The schemas that would be longer than `max_schema_length/0` in an environment named
  `environment`, of the applications that have a binding of their own, in their order (D-63).
  Creating the environment is refused while there is one.
  """
  @spec too_long_in(String.t()) :: [String.t()]
  def too_long_in(environment) do
    # A schema is too long exactly when its application's name is longer than what the
    # environment's leaves, so the query keeps only those.
    room = @room - String.length(environment)

    Repo.all(
      from a in with_binding(),
        where: fragment("length(?)", a.name) > ^room,
        order_by: a.name,
        select: a.name
    )
    |> Enum.map(&schema_name(&1, environment))
  end

  @doc """
  The environments where `application`'s schema would be longer than `max_schema_length/0`, in
  their order, while it has no binding of its own; none once it has one, since a new environment
  is then checked against it instead (D-63). Its first binding is refused while there is one.
  """
  @spec too_long_elsewhere(String.t()) :: [String.t()]
  def too_long_elsewhere(application) do
    if Repo.exists?(from a in with_binding(), where: a.name == ^application) do
      []
    else
      room = @room - String.length(application)

      Repo.all(
        from e in Environments.current(),
          where: fragment("length(?)", e.name) > ^room,
          order_by: e.name,
          select: e.name
      )
    end
  end

  @doc """
  `names`, the first #{@max_listed} of them joined, and how many more there are.

      iex> Ehos.Resources.listed(["a", "b"])
      "a, b"
  """
  @spec listed([String.t()]) :: String.t()
  def listed(names) do
    case Enum.split(names, @max_listed) do
      {shown, []} -> Enum.join(shown, ", ")
      {shown, rest} -> Enum.join(shown, ", ") <> " and #{length(rest)} more"
    end
  end

  @doc "The details a refusal keeps of `names`, under `key`: the first few, and how many in all."
  @spec listed_details(String.t(), [String.t()]) :: map()
  def listed_details(key, names),
    do: %{key => Enum.take(names, @max_listed), "count" => length(names)}

  # The applications that have a binding of their own, and so a schema.
  defp with_binding do
    from a in Application,
      where: a.id in subquery(from b in Binding, select: b.application_id)
  end

  @doc """
  The longest name an environment may have so that the schema of every application with a binding
  of its own fits in it, at most `Ehos.Environments.Environment.max_name_length/0` (D-63).
  """
  @spec longest_environment_name() :: non_neg_integer()
  def longest_environment_name do
    case Repo.one(from a in with_binding(), select: max(fragment("length(?)", a.name))) do
      nil ->
        Environment.max_name_length()

      longest when is_integer(longest) ->
        (@room - longest) |> max(0) |> min(Environment.max_name_length())
    end
  end

  @doc """
  The class of resource an environment may be bound to (D-57): a production environment to a
  resource serving production, any other to one serving non-production.
  """
  @spec serves(Environment.t()) :: Resource.serves()
  def serves(%Environment{type: :production}), do: :production
  def serves(%Environment{}), do: :non_production

  ## The register

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `entries:` from `EHOS_DATA_RESOURCES`, or nothing when it is unset,
  so the entries `config/config.exs` names (none) or `config/dev.exs` names hold.
  Raises `ArgumentError` on a list `settings/1` refuses, since a register that disagreed with the
  chart would bind environments to what is not there.
  """
  @spec from_env!(%{String.t() => String.t()}) :: [entries: [map()]] | []
  def from_env!(env) do
    case env["EHOS_DATA_RESOURCES"] do
      nil ->
        []

      json ->
        [entries: entries!(json)]
    end
  end

  defp entries!(json) do
    case settings(json) do
      {:ok, entries} -> entries
      {:error, message} -> raise ArgumentError, "EHOS_DATA_RESOURCES: #{message}"
    end
  end

  @doc """
  Reads the chart's list of resources, `EHOS_DATA_RESOURCES`: a JSON list of objects, each with a
  `name`, a `kind`, a `provider` and the major `version` it runs, and how many connections
  people's database sessions may take on it, `sessionConnections`, 10 when it is not given (D-149).
  An `external` one also has its `host`, a DNS name, its `port` and its `database`, as the chart
  checked them, and an instance in `ehos-data` has none of them (D-170). An `external` one may
  say `gone`, true or false, false when it is not given (D-192); an instance may not.
  The error says which entry is wrong and why.
  """
  @spec settings(String.t()) :: {:ok, [entry()]} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, list} when is_list(list) -> entries(list)
      _not_a_list -> {:error, "the data resources are not a JSON list"}
    end
  end

  defp entries(list) do
    list
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, &add_entry/2)
    |> case do
      {:ok, entries} -> {:ok, Enum.reverse(entries)}
      error -> error
    end
  end

  defp add_entry({item, index}, {:ok, entries}) do
    case entry(item, entries) do
      {:ok, entry} -> {:cont, {:ok, [entry | entries]}}
      {:error, why} -> {:halt, {:error, "the data resources' entry #{index} #{why}"}}
    end
  end

  defp entry(
         %{"name" => name, "kind" => kind, "provider" => provider, "version" => version} = item,
         entries
       ) do
    cond do
      not (is_binary(name) and String.length(name) <= @max_name_length and
               name =~ ~r/\A[a-z]([-a-z0-9]*[a-z0-9])?\z/) ->
        {:error,
         "has a name that is not a DNS label starting with a letter, of at most " <>
           "#{@max_name_length} characters"}

      Enum.any?(entries, &(&1.name == name)) ->
        {:error, "repeats the name #{name}"}

      provider not in Map.get(@kinds, kind, []) ->
        {:error, "is not one of the kinds and providers EHOS knows: #{inspect(@kinds)}"}

      not (is_integer(version) and version in 1..999) ->
        {:error, "has a version that is not a PostgreSQL major version"}

      true ->
        with {:ok, entry} <-
               located(%{name: name, kind: kind, provider: provider, version: version}, item),
             {:ok, entry} <- with_gone(entry, item),
             do: with_sessions(entry, item)
    end
  end

  defp entry(_item, _entries), do: {:error, "lacks a name, a kind, a provider or a version"}

  # D-170: where a database outside the installation is, in the forms the chart holds it to: a
  # lowercase DNS name that is not an address, and a name PostgreSQL takes unquoted.
  defp located(%{provider: "external"} = entry, %{
         "host" => host,
         "port" => port,
         "database" => db
       })
       when is_binary(host) and is_integer(port) and port in 1..65_535 and is_binary(db) do
    cond do
      not (byte_size(host) <= 253 and host =~ @host) ->
        {:error, "has a host that is not a lowercase DNS name"}

      not (db =~ ~r/\A[a-z_][a-z0-9_]{0,62}\z/) ->
        {:error, "has a database that is not a lowercase PostgreSQL name"}

      true ->
        {:ok, Map.merge(entry, %{host: host, port: port, database: db})}
    end
  end

  defp located(%{provider: "external"}, _item),
    do:
      {:error,
       "is outside the installation and lacks a host, a port from 1 to 65535 or a database"}

  defp located(entry, item) do
    if Enum.any?(@location, &Map.has_key?(item, Atom.to_string(&1))),
      do: {:error, "names a host, a port or a database, which only a database outside has"},
      else: {:ok, Map.merge(entry, %{host: nil, port: nil, database: nil})}
  end

  # D-192: only a database outside the installation can be gone for good.
  defp with_gone(%{provider: "external"} = entry, %{"gone" => gone}) when is_boolean(gone),
    do: {:ok, Map.put(entry, :gone, gone)}

  defp with_gone(%{provider: "external"}, %{"gone" => _gone}),
    do: {:error, "has a gone that is not true or false"}

  defp with_gone(_entry, %{"gone" => _gone}),
    do: {:error, "says gone, which only a database outside has"}

  defp with_gone(entry, _item), do: {:ok, Map.put(entry, :gone, false)}

  # D-149: how many connections people's data sessions may take on the instance.
  defp with_sessions(entry, %{"sessionConnections" => n})
       when is_integer(n) and n in 0..999_999,
       do: {:ok, Map.put(entry, :session_connections, n)}

  defp with_sessions(_entry, %{"sessionConnections" => _n}),
    do: {:error, "has sessionConnections that is not a whole number from 0 to 999999"}

  defp with_sessions(entry, _item),
    do: {:ok, Map.put(entry, :session_connections, @session_connections)}

  @doc """
  Registers each resource the chart lists, as the installation (`Scope.release/0`): a new one is
  inserted with no class, and one whose kind, provider, version or location changed is updated.
  Each is recorded as `resource.register`; one that is unchanged records nothing. A resource the
  chart no longer lists stays registered, since bindings may name it, and is marked not listed,
  recorded too, so nothing new is bound to it; listed again, it is bound as before.

  The list is refused as a whole, and nothing of it registered, when it gives a resource that a
  resource binding names another `host`, `port` or `database`, a provider's change included, or
  leaves out a database outside the installation that a binding names (`moves/1`, D-170, D-187):
  the binding's workloads would reach a database where their schema is not, or none. A host and
  the same host with one trailing dot are one place (#1774), so that dot alone is no move. The
  list is refused too when it marks gone a database that a binding of an environment that is not
  removed names (`gone_bound/1`, D-192). The
  refusal is recorded as `resource.register`, with the resources it names, and a changed `version`
  alone still registers.
  """
  @spec register([entry()]) ::
          {:ok, [{String.t(), :registered | :changed | :unchanged | :unlisted}]}
          | {:error, register_refusal()}
  def register(entries) do
    # An entry with no location, as `config/dev.exs` lists an instance, has none, and none is gone.
    entries =
      Enum.map(
        entries,
        &(Map.from_keys(@location, nil) |> Map.put(:gone, false) |> Map.merge(&1))
      )

    Repo.transact(fn ->
      _locked = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@register_lock])

      with {:moved, []} <- {:moved, moved(entries)},
           {:gone_bound, []} <- {:gone_bound, gone_bound(entries)} do
        {:ok, Enum.map(entries, &register_one/1) ++ unlisted(entries)}
      else
        {reason, names} -> {:error, {reason, names}}
      end
    end)
    |> register_refused()
  end

  defp register_refused({:error, {reason, names}} = refusal) do
    _ =
      Audit.refused(Scope.release(), "resource.register", reason,
        details: listed_details("resources", names)
      )

    refusal
  end

  defp register_refused(registered), do: registered

  # The names of the resources that a resource binding names and that `entries` move or take away
  # (`moves/1`), once their rows are locked.
  defp moved(entries) do
    names = Enum.map(entries, & &1.name)

    # #1637: a binding's insert holds FOR KEY SHARE on its resource's row until it commits, which
    # FOR UPDATE waits for; and one that starts after waits for this transaction. So the bindings
    # read next are every one committed, under READ COMMITTED, and none is made before the
    # register commits. Every database outside the installation's row too, since one the list no
    # longer names is checked as well.
    _locked =
      Repo.all(
        from r in Resource,
          where: r.name in ^names or r.provider == "external",
          lock: "FOR UPDATE",
          select: r.id
      )

    moves(entries)
  end

  # D-187: the check before an upgrade runs these within its Job's deadline, after its wait for the
  # database. Ecto's default, stated here as the bound the check is sized against; a query past it
  # leaves the upgrade unchecked (Ehos.Release.refuse_moves/1).
  @moves_timeout :timer.seconds(15)

  @doc """
  The names of the resources that a resource binding names and that `entries`, the chart's list,
  would move (D-170, D-187): a `host`, a `port` or a `database` changed, a provider's change
  included, which covers a name moved between the instances and the databases outside the
  installation; and a database outside the installation that the list no longer names. A host
  and the same host with one trailing dot are one place (#1774). Those the
  list names come first, in its order, then those it leaves out, by name. An instance the list no
  longer names stays, as its `Cluster` does.

  The check before an upgrade (`Ehos.Release.refuse_moves/1`) runs it against the database of the
  version before, whose migrations have not run, so it reads only the columns of resources and
  resource bindings that every version has, and the location where it is there: a database
  without it holds no resource outside the installation.
  """
  @spec moves([entry()]) :: [String.t()]
  def moves(entries) do
    entries = Enum.map(entries, &Map.merge(Map.from_keys(@location, nil), &1))
    listed = MapSet.new(entries, & &1.name)
    bound = bound_resources()

    changed =
      for %{name: name} = entry <- entries,
          {_provider, location} <- [Map.get(bound, name)],
          same_place(Map.take(entry, @location)) != same_place(location),
          do: name

    gone =
      for {name, {"external", _location}} <- bound,
          not MapSet.member?(listed, name),
          do: name

    changed ++ Enum.sort(gone)
  end

  @doc """
  The names of the databases outside the installation that `entries`, the chart's list, marks
  `gone` and that a resource binding of an environment that is not removed names, in the list's
  order (D-192). Such an environment is removed or unbound first, and its data is kept.

  The check before an upgrade (`Ehos.Release.refuse_moves/1`) runs it against the database of the
  version before, as `moves/1`. It reads nothing when no entry is gone.
  """
  @spec gone_bound([entry()]) :: [String.t()]
  def gone_bound(entries) do
    case for(%{gone: true, name: name} <- entries, do: name) do
      [] ->
        []

      gone ->
        live =
          from(b in Binding,
            join: r in Resource,
            on: r.id == b.resource_id,
            join: e in Environment,
            on: e.id == b.environment_id,
            where: r.name in ^gone and is_nil(e.removed_at),
            distinct: true,
            select: r.name
          )
          |> Repo.all(timeout: @moves_timeout)
          |> MapSet.new()

        Enum.filter(gone, &MapSet.member?(live, &1))
    end
  end

  # #1774: a host and the same host with its trailing dot name one server, so giving the dot that
  # a certificate asks for does not move a bound database.
  defp same_place(%{host: host} = location) when is_binary(host),
    do: %{location | host: String.replace_suffix(host, ".", "")}

  defp same_place(location), do: location

  defp bound_resources do
    if located?() do
      from(r in Resource, where: r.id in subquery(from b in Binding, select: b.resource_id))
      |> select([r], {r.name, {r.provider, map(r, ^@location)}})
      |> Repo.all(timeout: @moves_timeout)
      |> Map.new()
    else
      unlocated_resources()
    end
  end

  # A database the location's migration has not reached, before the upgrade that brings it:
  # every resource there is an instance.
  # The table the queries name, as the search path finds it.
  defp located? do
    Repo.exists?(
      from(a in "pg_attribute",
        prefix: "pg_catalog",
        where:
          a.attrelid == fragment("to_regclass('resources')") and a.attname == "host" and
            not a.attisdropped
      ),
      timeout: @moves_timeout
    )
  end

  defp unlocated_resources do
    from(r in Resource,
      where: r.id in subquery(from b in Binding, select: b.resource_id),
      select: {r.name, r.provider}
    )
    |> Repo.all(timeout: @moves_timeout)
    |> Map.new(fn {name, provider} -> {name, {provider, Map.from_keys(@location, nil)}} end)
  end

  defp register_one(%{name: name} = entry) do
    fields = entry |> Map.take(@registered) |> Map.put(:listed, true)

    case Repo.get_by(Resource, name: name) do
      nil ->
        resource = Repo.insert!(struct(Resource, entry))
        _ = Audit.allowed!(Scope.release(), "resource.register", details: details(resource))
        {name, :registered}

      %Resource{} = resource ->
        if Map.take(resource, [:listed | @registered]) == fields do
          {name, :unchanged}
        else
          changed = resource |> Ecto.Changeset.change(fields) |> Repo.update!()

          _ =
            Audit.allowed!(Scope.release(), "resource.register",
              details:
                changed
                |> details()
                |> Map.put("previous", registered_details(resource))
                |> relisted(resource)
            )

          {name, :changed}
        end
    end
  end

  # #1691: a resource listed again says so, as its unlisting did.
  defp relisted(details, %Resource{listed: false}),
    do: details |> Map.put("listed", true) |> put_in(["previous", "listed"], false)

  defp relisted(details, %Resource{}), do: details

  # #1691: a resource the list no longer names, marked once, each recorded.
  defp unlisted(entries) do
    names = Enum.map(entries, & &1.name)
    now = DateTime.utc_now(:second)

    {_count, unlisted} =
      Repo.update_all(
        from(r in Resource, where: r.listed and r.name not in ^names, select: r),
        set: [listed: false, updated_at: now]
      )

    for resource <- Enum.sort_by(unlisted, & &1.name) do
      _ =
        Audit.allowed!(Scope.release(), "resource.register",
          details: Map.put(details(resource), "listed", false)
        )

      {resource.name, :unlisted}
    end
  end

  @doc """
  Every registered resource, in the order of its name, for `scope`, who must hold one of D-82's
  platform capabilities anywhere, as the Resources page asks. A refusal is recorded as
  `resource.read`.
  """
  @spec list(Scope.t() | nil) :: {:ok, [Resource.t()]} | {:error, :forbidden}
  def list(scope) do
    with :ok <- Environments.may_read(scope, "resource.read"), do: {:ok, list_resources()}
  end

  @doc "Every registered resource, in the order of its name."
  @spec list_resources() :: [Resource.t()]
  def list_resources, do: Repo.all(from r in Resource, order_by: r.name)

  @doc """
  `resource` read again `FOR SHARE` in the caller's transaction, if the chart still lists it, or
  `{:error, :not_listed}`: a register that marks it not listed waits for that transaction to
  commit, or is seen by it.
  """
  @spec locked_listed(Resource.t()) :: {:ok, Resource.t()} | {:error, :not_listed}
  def locked_listed(%Resource{} = resource) do
    case current(resource) do
      {:ok, %Resource{listed: true} = listed} -> {:ok, listed}
      {:ok, %Resource{}} -> {:error, :not_listed}
    end
  end

  @doc """
  The instances in the installation that the chart no longer lists, in the order of their name:
  registered still, since bindings may name them, with the settings the chart last gave them.
  """
  @spec unlisted_instances() :: [Resource.t()]
  def unlisted_instances,
    do:
      Repo.all(
        from r in Resource,
          where: r.provider == "cloudnativepg" and not r.listed,
          order_by: r.name
      )

  @doc """
  The resource named `name`, for `scope`, who must hold one of D-82's platform capabilities
  anywhere, as `list/1` asks: with what the last check of a database outside the installation
  found (`check/1`, nil for an instance), the groups' members left out unless `scope` may manage
  resources (D-170), and the bindings that name it. A refusal is recorded as `resource.read`.
  """
  @spec show(Scope.t() | nil, String.t()) ::
          {:ok, %{resource: Resource.t(), check: Check.t() | nil, bindings: [Binding.t()]}}
          | {:error, :forbidden | :not_found}
  def show(scope, name) when is_binary(name) do
    with :ok <- Environments.may_read(scope, "resource.read"),
         do: shown(get_resource_by_name(name), scope)
  end

  defp shown(nil, _scope), do: {:error, :not_found}

  defp shown(%Resource{} = resource, scope) do
    check = resource |> check() |> members_for(scope)
    {:ok, %{resource: resource, check: check, bindings: bound_to(resource)}}
  end

  defp members_for(nil, _scope), do: nil

  defp members_for(%Check{} = check, scope),
    do: if(manage?(scope), do: check, else: Check.without_members(check))

  # Each binding that names `resource`, with its environment and application, in their names' order.
  defp bound_to(%Resource{id: id}) do
    Repo.all(
      from b in Binding,
        where: b.resource_id == ^id,
        join: e in assoc(b, :environment),
        left_join: a in assoc(b, :application),
        order_by: [asc: e.name, asc: not is_nil(b.application_id), asc: a.name],
        preload: [environment: e, application: a]
    )
  end

  @doc """
  The names of the environments, not removed, within `place` where a resource binding names a
  database outside the installation (D-170), and so where a role binding of a data role opens
  nothing, in name order. `place` is a role binding's scope: the whole platform, an application,
  whose own bindings count, or an application in one environment, where its own binding counts, or
  else the environment's default.
  """
  @spec outside_environments(Authority.scope()) :: [String.t()]
  def outside_environments(place) do
    from(b in Binding,
      as: :binding,
      join: r in assoc(b, :resource),
      join: e in assoc(b, :environment),
      where: r.provider == "external" and is_nil(e.removed_at),
      distinct: true,
      order_by: e.name,
      select: e.name
    )
    |> within(place)
    |> Repo.all()
  end

  defp within(query, :platform), do: query

  defp within(query, {:application, application_id}),
    do: where(query, [b], b.application_id == ^application_id)

  # The application's own binding there, or else the environment's default, as a deployment of it
  # would be bound (`resolve/4`); no other application's binding counts.
  defp within(query, {:application, application_id, environment_id}) do
    where(
      query,
      [b],
      b.environment_id == ^environment_id and
        (b.application_id == ^application_id or
           (is_nil(b.application_id) and
              not exists(
                from o in Binding,
                  where:
                    o.environment_id == ^environment_id and o.application_id == ^application_id and
                      o.kind == parent_as(:binding).kind
              )))
    )
  end

  @doc """
  What the last check of `resource` found (D-170), as its `EhosResource` says it, read from the
  cluster now; nil for an instance in `ehos-data`, which the operator does not check this way.
  """
  @spec check(Resource.t()) :: Check.t() | nil
  def check(%Resource{provider: "external", name: name} = resource),
    do: Check.from_object(resource, Cluster.current().resource_object(name))

  def check(%Resource{}), do: nil

  @doc """
  `check/1` for each database outside the installation among `resources`, by name, from one read
  of the cluster; an instance has no entry. Without one, the cluster is not read.
  """
  @spec checks([Resource.t()]) :: %{String.t() => Check.t()}
  def checks(resources) do
    case Enum.filter(resources, &(&1.provider == "external")) do
      [] -> %{}
      external -> external |> checked(Cluster.current().resource_objects()) |> Map.new()
    end
  end

  defp checked(resources, {:ok, objects}) do
    by_name =
      Map.new(for %{"metadata" => %{"name" => name}} = object <- objects, do: {name, object})

    for resource <- resources do
      found =
        case Map.fetch(by_name, resource.name) do
          {:ok, object} -> {:ok, object}
          :error -> {:error, :not_found}
        end

      {resource.name, Check.from_object(resource, found)}
    end
  end

  defp checked(resources, {:error, reason}),
    do:
      for(
        resource <- resources,
        do: {resource.name, Check.from_object(resource, {:error, reason})}
      )

  @doc """
  The resources `environment` may be bound to: its class's, of any kind, that the chart still
  lists and does not mark gone (D-192), in name order.
  """
  @spec bindable(Environment.t()) :: [Resource.t()]
  def bindable(%Environment{} = environment) do
    serves = serves(environment)

    Repo.all(
      from r in Resource,
        where: r.serves == ^serves and r.listed and not r.gone,
        order_by: r.name
    )
  end

  @doc """
  The ids among `ids` of the resources the chart marks gone (D-192), read under FOR SHARE, so a
  register that marks one waits for the caller's transaction, or is seen by it. Call it inside the
  transaction that binds them.
  """
  @spec marked_gone([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def marked_gone([]), do: MapSet.new()

  def marked_gone(ids) do
    Repo.all(from r in Resource, where: r.id in ^ids and r.gone, lock: "FOR SHARE", select: r.id)
    |> MapSet.new()
  end

  @doc "Gets the resource with this id, or nil, also when the id is not a UUID."
  @spec get_resource(term()) :: Resource.t() | nil
  def get_resource(id), do: get(Resource, id)

  @doc "Gets the application with this id, to bind, or nil, also when the id is not a UUID."
  @spec get_application(term()) :: Application.t() | nil
  def get_application(id), do: get(Application, id)

  # A form's value may be anything a request sends: only a UUID's string names a row.
  defp get(schema, id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(schema, id)
      :error -> nil
    end
  end

  defp get(_schema, _id), do: nil

  @doc """
  Names the resource called `name` as `template`'s default for its kind of need, as
  `bind_template/3` decides it, for the console's template forms and the API.
  With a `kind`, a resource of another kind is refused as `:other_kind`; a name no resource has is
  `:not_registered`. Neither of these is a decision, so neither is recorded: a caller checks first
  that `scope` may manage templates (`Ehos.Environments.Templates.may_manage/3`), so someone who
  may not learns nothing of the resources there are.
  """
  @spec bind_template_named(Scope.t() | nil, Template.t(), String.t(), String.t() | nil) ::
          {:ok, TemplateBinding.t()}
          | {:error, Templates.refusal() | :not_registered | :other_kind}
  def bind_template_named(scope, %Template{} = template, name, kind \\ nil)
      when is_binary(name) do
    with {:ok, resource} <- registered(name),
         :ok <- of_kind(resource, kind),
         do: bind_template(scope, template, resource)
  end

  @doc """
  Names `resource` as `template`'s default for its kind of need, in place of the one it named, as
  a decision of `scope`, who needs `ehos.environment.manage` (`Ehos.Environments.Templates.bind/4`).
  Refused for a resource whose class is not set, for one serving production (D-57), and for one
  the chart no longer lists.
  """
  @spec bind_template(Scope.t() | nil, Template.t(), Resource.t()) ::
          {:ok, TemplateBinding.t()} | {:error, Templates.refusal()}
  def bind_template(scope, %Template{} = template, %Resource{} = resource),
    do: Templates.bind(scope, template, resource, &non_production/1)

  # D-57: only what serves non-production, read again so a class set meanwhile is seen, and under
  # FOR SHARE, so a register that marks it not listed waits for this bind or is seen by it.
  defp non_production(%Resource{id: id}) do
    case Repo.one(from r in Resource, where: r.id == ^id, lock: "FOR SHARE") do
      %Resource{listed: false} -> {:error, :not_listed}
      %Resource{gone: true} -> {:error, :gone}
      %Resource{serves: :non_production} = resource -> {:ok, resource}
      %Resource{serves: nil} -> {:error, :not_classified}
      %Resource{serves: :production} -> {:error, :across_the_line}
      nil -> {:error, :not_found}
    end
  end

  defp registered(name) do
    case get_resource_by_name(name) do
      nil -> {:error, :not_registered}
      resource -> {:ok, resource}
    end
  end

  defp of_kind(_resource, nil), do: :ok
  defp of_kind(%Resource{kind: kind}, kind), do: :ok
  defp of_kind(_resource, _kind), do: {:error, :other_kind}

  @doc "Gets the resource with this name, or nil."
  @spec get_resource_by_name(String.t()) :: Resource.t() | nil
  def get_resource_by_name(name) when is_binary(name), do: Repo.get_by(Resource, name: name)

  @doc """
  Sets whether `resource` serves production environments or non-production ones, as a decision of
  `scope` (D-57). `serves` is `"production"` or `"non_production"`. It is set once: refused, and
  recorded, when it is set already, since every binding was checked against it.
  """
  @spec classify(Scope.t() | nil, Resource.t(), String.t() | atom()) ::
          {:ok, Resource.t()} | {:error, refusal()}
  def classify(scope, %Resource{} = resource, serves) do
    entry = [
      capability: @manage,
      details: Map.put(details(resource), "serves", Audit.given(serves))
    ]

    Audit.decide(scope, "resource.classify", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, serves} <- cast_serves(serves),
           do: set_class(resource, serves)
    end)
  end

  # Only a resource whose class is not set: two people setting it at once, one wins.
  defp set_class(resource, serves) do
    now = DateTime.utc_now(:second)
    query = from r in Resource, where: r.id == ^resource.id and is_nil(r.serves), select: r

    case Repo.update_all(query, set: [serves: serves, serves_set_at: now, updated_at: now]) do
      {1, [classified]} -> {:ok, classified, details: details(classified)}
      {0, []} -> {:error, :already_set}
    end
  end

  defp cast_serves(serves) when serves in [:production, :non_production], do: {:ok, serves}
  defp cast_serves("production"), do: {:ok, :production}
  defp cast_serves("non_production"), do: {:ok, :non_production}
  defp cast_serves(_serves), do: {:error, :invalid}

  ## Bindings

  @doc """
  The bindings in `environment`, defaults first, then each application's, with their resource and
  application.
  """
  @spec bindings(Environment.t()) :: [Binding.t()]
  def bindings(%Environment{id: id}) do
    Repo.all(
      from b in Binding,
        where: b.environment_id == ^id,
        left_join: a in assoc(b, :application),
        order_by: [asc: not is_nil(b.application_id), asc: b.kind, asc: a.name],
        preload: [:resource, application: a]
    )
  end

  @doc """
  Binds `resource` as `environment`'s default for its kind, as a decision of `scope`, in place of
  the default there was. Refused across D-57's line, to a resource whose class is not set or that
  the chart no longer lists, and when a deployment has used the default there was.
  """
  @spec bind_default(Scope.t() | nil, Environment.t(), Resource.t()) ::
          {:ok, Binding.t()} | {:error, refusal() | Ecto.Changeset.t()}
  def bind_default(scope, %Environment{} = environment, %Resource{} = resource) do
    entry = [capability: @manage, details: binding_details(environment, resource, nil)]

    Audit.decide(scope, "resource.bind", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, environment} <- locked(environment),
           {:ok, resource} <- current(resource),
           :ok <- still_listed(resource),
           :ok <- on_its_side(environment, resource),
           do: put_default(environment, resource)
    end)
  end

  defp put_default(environment, resource) do
    existing = locked_binding(environment, resource.kind, nil)

    with :ok <- unused(existing),
         {:ok, binding} <-
           (existing || %Binding{environment_id: environment.id, kind: resource.kind})
           |> Binding.changeset(%{resource_id: resource.id})
           |> Repo.insert_or_update() do
      {:ok, binding, details: moved(binding_details(environment, resource, nil), existing)}
    end
  end

  @doc """
  Binds the resource the form that created `environment` chose, by its id, as the environment's
  default (D-54): a decision of its own once the environment exists, as `bind_default/3` makes it.
  `:none` when there is nothing to bind: an ephemeral environment, whose defaults came from its
  template (D-98), or an id that names no resource.
  """
  @spec bind_chosen_default(Scope.t() | nil, Environment.t(), term()) ::
          {:ok, Binding.t(), Resource.t()} | :none | {:error, refusal() | Ecto.Changeset.t()}
  def bind_chosen_default(scope, %Environment{type: :production} = environment, id) do
    case get_resource(id) do
      nil ->
        :none

      resource ->
        bind_default_with(scope, environment, resource)
    end
  end

  def bind_chosen_default(_scope, %Environment{}, _id), do: :none

  defp bind_default_with(scope, environment, resource) do
    with {:ok, binding} <- bind_default(scope, environment, resource),
         do: {:ok, binding, resource}
  end

  @doc """
  Binds `resource` as `application`'s own in `environment`, as a decision of `scope`: its schema
  there, `ehos_<application>_<environment>`, goes on that resource rather than on the default's.
  Refused across D-57's line, to a resource whose class is not set or that the chart no longer
  lists, when the application's binding
  there has been used by a deployment, when the schema's name is another binding's or too long, and,
  for the application's first binding, when its schema would be too long in another environment
  (D-63).
  """
  @spec bind_application(Scope.t() | nil, Environment.t(), Application.t(), Resource.t()) ::
          {:ok, Binding.t()} | {:error, refusal() | Ecto.Changeset.t()}
  def bind_application(
        scope,
        %Environment{} = environment,
        %Application{} = application,
        resource
      ) do
    schema = schema_name(application.name, environment.name)

    entry = [
      capability: @manage,
      scope: {:application, application.id, environment.id},
      details: binding_details(environment, resource, schema)
    ]

    Audit.decide(scope, "resource.bind", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, environment} <- locked(environment),
           {:ok, resource} <- current(resource),
           :ok <- still_listed(resource),
           :ok <- on_its_side(environment, resource),
           :ok <- its_own(environment, application),
           :ok <- fits(schema),
           :ok <- fits_elsewhere(application),
           existing = locked_binding(environment, resource.kind, application.id),
           :ok <- unused(existing),
           do: put_own(existing, environment, application, resource, schema)
    end)
  end

  @doc """
  `bind_application/4` for the application named `name`, as the API names it: `:no_application`
  when no application has that name, and a schema too long in other environments refused with
  their names (D-63).
  """
  @spec bind_application_named(Scope.t() | nil, Environment.t(), String.t(), Resource.t()) ::
          {:ok, Binding.t()}
          | {:error,
             refusal()
             | :no_application
             | {:schema_too_long_elsewhere, [String.t()]}
             | Ecto.Changeset.t()}
  def bind_application_named(scope, %Environment{} = environment, name, resource)
      when is_binary(name) do
    case Applications.get_application_by_name(name) do
      nil -> {:error, :no_application}
      application -> bind_application_saying_where(scope, environment, application, resource)
    end
  end

  @doc """
  `bind_application/4`, with a schema too long in other environments refused with their names, as
  the console and the API say it (D-63). The names are read once the refusal is recorded.
  """
  @spec bind_application_saying_where(
          Scope.t() | nil,
          Environment.t(),
          Application.t(),
          Resource.t()
        ) ::
          {:ok, Binding.t()}
          | {:error, refusal() | {:schema_too_long_elsewhere, [String.t()]} | Ecto.Changeset.t()}
  def bind_application_saying_where(scope, environment, application, resource) do
    case bind_application(scope, environment, application, resource) do
      {:error, :schema_too_long_elsewhere} ->
        {:error, {:schema_too_long_elsewhere, too_long_elsewhere(application.name)}}

      result ->
        result
    end
  end

  # D-98, #654: another application's ephemeral environment holds nothing of this one.
  defp its_own(environment, application) do
    if Environments.of_application?(environment, application.id),
      do: :ok,
      else: {:error, :not_its_environment}
  end

  defp put_own(existing, environment, application, resource, schema) do
    (existing ||
       %Binding{
         environment_id: environment.id,
         kind: resource.kind,
         application_id: application.id,
         schema: schema
       })
    |> Binding.changeset(%{resource_id: resource.id})
    |> Repo.insert_or_update()
    |> case do
      {:ok, binding} ->
        {:ok, binding, details: moved(binding_details(environment, resource, schema), existing)}

      # The unique index on the schema's name; its length was checked before.
      {:error, %Ecto.Changeset{errors: [schema: {_message, [constraint: :unique] ++ _}]}} ->
        {:error, :schema_taken}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Removes `binding`, as a decision of `scope`. Refused once a deployment has used it: moving an
  application's data is its own decision (D-54).
  """
  @spec unbind(Scope.t() | nil, Binding.t()) :: {:ok, Binding.t()} | {:error, refusal()}
  def unbind(scope, %Binding{} = binding) do
    binding = Repo.preload(binding, [:environment, :resource, :application])

    entry = [
      capability: @manage,
      scope: binding_scope(binding),
      details: binding_details(binding.environment, binding.resource, binding.schema)
    ]

    Audit.decide(scope, "resource.unbind", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, _environment} <- locked(binding.environment),
           %Binding{} = current <-
             Repo.one(from b in Binding, where: b.id == ^binding.id, lock: "FOR UPDATE") ||
               {:error, :not_found},
           :ok <- unused(current) do
        {:ok, Repo.delete!(current), []}
      end
    end)
  end

  @doc """
  Deletes the resource bindings of the environments removed at or before `removed_before` whose
  schema none of `named` holds, and answers how many (D-101): a teardown keeps a schema's name
  until no deployment object names it.

  For each one with a schema on a database outside the installation whose `EhosResource` reports
  it gone for good (`Check`'s `gone`), it records `resource.left` as the governance plane, in the
  same transaction: the resource, the schema and its four roles, which the teardown left there
  (D-192). The operator's status names none of them. A binding deleted while an upgrade has
  written the object again, before the operator's next pass, is recorded by none. One with a
  schema on a database outside whose object cannot be read now is left to the next call.
  """
  @spec release_bindings(DateTime.t(), [String.t()]) :: non_neg_integer()
  def release_bindings(removed_before, named) do
    released =
      from b in Binding,
        join: e in assoc(b, :environment),
        where: e.removed_at <= ^removed_before,
        where: is_nil(b.schema) or b.schema not in ^named

    {gone, unread} = gone_resources(released)

    # A binding with a schema on a database whose object cannot be read now waits for a pass that
    # can say whether it is gone, so what a teardown left there is not deleted unrecorded.
    released =
      from [b, _e] in released, where: is_nil(b.schema) or b.resource_id not in ^unread

    {:ok, count} =
      Repo.transact(fn ->
        {count, deleted} = Repo.delete_all(select(released, [b], b))

        _recorded =
          for %Binding{schema: schema, resource_id: id} = binding <- deleted,
              schema != nil and MapSet.member?(gone, id),
              do: left!(binding)

        {:ok, count}
      end)

    count
  end

  # The ids of the databases outside the installation, among those `released` bindings with a
  # schema name, that their objects report gone, and those whose object cannot be read now; the
  # cluster is read only when there is one.
  defp gone_resources(released) do
    resources =
      Repo.all(
        from [b, _e] in released,
          join: r in assoc(b, :resource),
          where: r.provider == "external" and not is_nil(b.schema),
          distinct: true,
          select: r
      )

    checks = checks(resources)

    MapSet.new(
      for %Resource{id: id, name: name} <- resources,
          match?(%Check{gone: true}, checks[name]),
          do: id
    )
    |> then(
      &{&1,
       for(%Resource{id: id, name: name} <- resources, checks[name].state == :unread, do: id)}
    )
  end

  defp left!(binding) do
    binding = Repo.preload(binding, [:environment, :resource])

    Audit.allowed!(Scope.governance(), "resource.left",
      scope: binding_scope(binding),
      details:
        binding.environment
        |> binding_details(binding.resource, binding.schema)
        |> Map.put(
          "roles",
          for(role <- ~w(owner app read write), do: "#{binding.schema}_#{role}")
        )
    )
  end

  @doc """
  Records, as a decision of `scope`, that `binding`'s data was dropped on purpose (#1682): EHOS
  forgets that an earlier deployment had it ready (`data_ready/3`), so the next deployment there
  makes the schema again, empty, where it would be refused because the data is gone (D-170). A
  binding whose data no deployment had ready is left as it is. Refused (`:not_outside`) for an
  environment's default, and for a binding to a resource that is not a database outside the
  installation, where nothing reads it; and (`:deploying`) while a deployment of the application
  there is pending or activating, which would record the data ready again once active.

  The governance plane says whether the data was ready in each deployment (D-170), so a
  compromised one gains nothing from this. A person who manages resources gains the decision
  that the data was dropped on purpose: one taken when the entry points at another database makes
  an empty schema there, which the guide and the `DataGone` sentence warn of. It is recorded.
  """
  @spec data_dropped(Scope.t() | nil, Binding.t()) :: {:ok, Binding.t()} | {:error, refusal()}
  def data_dropped(scope, %Binding{} = binding) do
    binding = Repo.preload(binding, [:environment, :resource, :application])

    entry = [
      capability: @manage,
      scope: binding_scope(binding),
      details: binding_details(binding.environment, binding.resource, binding.schema)
    ]

    Audit.decide(scope, "resource.data_dropped", entry, fn ->
      with :ok <- permitted(scope),
           :ok <- deployments_held(binding.environment),
           {:ok, _environment} <- locked(binding.environment),
           %Binding{} = current <-
             Repo.one(from b in Binding, where: b.id == ^binding.id, lock: "FOR UPDATE") ||
               {:error, :not_found},
           :ok <- outside(Repo.preload(current, :resource)),
           :ok <- settled(current) do
        forgotten(current)
      end
    end)
  end

  defp outside(%Binding{application_id: id, resource: %Resource{provider: "external"}})
       when not is_nil(id),
       do: :ok

  defp outside(_binding), do: {:error, :not_outside}

  # The environment's deployment lock, which every decision of a deployment there takes first,
  # rotations included (Ehos.Deployments.Locks, whose key this is): a decision made meanwhile is
  # seen by `settled/1`, or waits for the reset and sees it. Taken first here too, so the two do
  # not deadlock. Ehos.Deployments depends on this context, so the key is repeated.
  @deploy_lock 0x45484450

  defp deployments_held(%Environment{id: id}) do
    _locked = Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [@deploy_lock, id])
    :ok
  end

  # A deployment decided before the reset, still on its way to active, would record the data
  # ready again when it gets there (Ehos.Deployments.Realisation), and the next deployment would
  # then refuse the data gone: refused until it is active or failed. Read without the schema,
  # which is Ehos.Deployments'.
  defp settled(%Binding{application_id: application_id, environment_id: environment_id}) do
    deploying =
      Repo.exists?(
        from d in "deployments",
          where:
            d.application_id == type(^application_id, :binary_id) and
              d.environment_id == type(^environment_id, :binary_id) and
              d.state in ["pending", "activating"]
      )

    if deploying, do: {:error, :deploying}, else: :ok
  end

  defp forgotten(%Binding{data_ready_at: nil} = binding), do: {:ok, binding, []}

  defp forgotten(%Binding{data_ready_at: ready_at} = binding) do
    forgotten = binding |> Binding.changeset(%{data_ready_at: nil}) |> Repo.update!()
    {:ok, forgotten, details: %{"data_ready_at" => DateTime.to_iso8601(ready_at)}}
  end

  @doc """
  The applications `scope`'s person may give a binding of their own, in the order of their name:
  every application for a holder of `ehos.resource.manage`, none for anyone else.
  """
  @spec applications(Scope.t() | nil) :: [Application.t()]
  def applications(scope) do
    if manage?(scope), do: Repo.all(from a in Application, order_by: a.name), else: []
  end

  @doc "`binding` with its resource and application, as `bindings/1` gives them."
  @spec with_names(Binding.t()) :: Binding.t()
  def with_names(%Binding{} = binding) do
    # Matched, so the result is a binding and not the list Repo.preload/2 also returns.
    %Binding{} = Repo.preload(binding, [:resource, :application])
  end

  @doc "Gets the binding with this id, or nil, also when the id is not a UUID."
  @spec get_binding(term()) :: Binding.t() | nil
  def get_binding(id), do: get(Binding, id)

  @doc """
  Which resource, and which schema, a need of `kind` would get for the application named
  `application` in `environment`, whose manifest asks for `version` (`"16"`, `">= 16"` or nil):
  the application's own binding there, or else the environment's default, with the schema's name
  derived as a deployment would (D-54). Refused, with the reason, when neither exists, when the
  resource is across D-57's line or does not run that version, and when the schema's name would be
  another binding's or too long. It decides nothing.
  """
  @spec resolve(Environment.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, Resource.t(), String.t()} | {:error, unresolved()}
  def resolve(%Environment{} = environment, application, kind, version \\ nil) do
    own =
      Repo.one(
        from b in Binding,
          join: a in assoc(b, :application),
          where:
            b.environment_id == ^environment.id and b.kind == ^kind and a.name == ^application,
          preload: :resource
      )

    with {:ok, resource, schema} <- own_or_default(own, environment, application, kind),
         :ok <- resolved_side(environment, resource) do
      if runs?(resource, version),
        do: {:ok, resource, schema},
        else: {:error, {:version, resource}}
    end
  end

  @doc """
  Whether `application` has a binding of its own for a need of `kind` in `environment` that a
  deployment has used, which does not move and stays bound (D-54).
  """
  @spec used?(Environment.t(), Application.t(), String.t()) :: boolean()
  def used?(%Environment{id: environment_id}, %Application{id: application_id}, kind) do
    Repo.exists?(
      from b in Binding,
        where:
          b.environment_id == ^environment_id and b.application_id == ^application_id and
            b.kind == ^kind and not is_nil(b.used_at)
    )
  end

  @doc """
  The schema of the used binding of `application_id` in `environment_id` for a need of `kind` on
  the resource `resource_id`, or nil when there is none there: the schema whose groups a database
  session's role on that resource joins, which a client sets as its `search_path` (D-171).
  """
  @spec used_schema(Ecto.UUID.t(), Ecto.UUID.t(), String.t(), Ecto.UUID.t()) :: String.t() | nil
  def used_schema(environment_id, application_id, kind, resource_id) do
    Repo.one(
      from b in Binding,
        where:
          b.environment_id == ^environment_id and b.application_id == ^application_id and
            b.kind == ^kind and b.resource_id == ^resource_id and not is_nil(b.used_at),
        select: b.schema
    )
  end

  @doc """
  `application`'s own binding for a need of `kind` in `environment` that a deployment has used,
  with its resource, or nil: where a person's database session on its data goes (D-171).
  """
  @spec used_binding(Environment.t(), Application.t(), String.t()) :: Binding.t() | nil
  def used_binding(%Environment{id: environment_id}, %Application{id: application_id}, kind) do
    Repo.one(
      from b in Binding,
        where:
          b.environment_id == ^environment_id and b.application_id == ^application_id and
            b.kind == ^kind and not is_nil(b.used_at),
        preload: :resource
    )
  end

  @doc """
  Binds a need of `kind` for `application` in `environment` to `resource` and `schema`, as
  `resolve/4` found them, and marks the binding used, for a deployment that has authorized it,
  inside its transaction (D-54). An application with no binding of its own there gets one, the
  default's resource with its schema, so its data stays where it was put when the default moves.
  Once used, a binding does not move. A binding not used yet goes on no resource the chart no
  longer lists, read again here under a lock: `{:not_listed, resource}`.

  The unique index on the schema's name is what keeps two applications on one default from sharing
  a derived name (`a-b` in `c`, `a` in `b-c`): the second is refused with `{:schema_taken, schema}`.
  An own binding found holding another resource or schema than `resolve/4` gave, because it moved
  since, is `{:error, :moved}`.
  """
  @spec claim(Environment.t(), Application.t(), String.t(), Resource.t(), String.t()) ::
          {:ok, Binding.t()}
          | {:error,
             :moved
             | {:schema_taken, String.t()}
             | {:not_listed, Resource.t()}
             | Ecto.Changeset.t()}
  def claim(%Environment{} = environment, %Application{} = application, kind, resource, schema) do
    now = DateTime.utc_now(:second)

    case locked_binding(environment, kind, application.id) do
      nil ->
        claimed_new(environment, application, kind, resource, schema, now)

      %Binding{resource_id: resource_id, schema: ^schema, used_at: nil} = binding
      when resource_id == resource.id ->
        first_used(binding, resource, now)

      # Used already: its data stays where it is (D-54).
      %Binding{resource_id: resource_id, schema: ^schema} = binding
      when resource_id == resource.id ->
        {:ok, binding}

      %Binding{} ->
        {:error, :moved}
    end
  end

  # #1691: a new schema goes on no resource the chart no longer lists, read again under FOR SHARE,
  # so a register that marks it waits for this claim or is seen by it.
  defp claimed_new(environment, application, kind, resource, schema, now) do
    with {:ok, _listed} <- listed_now(resource) do
      %Binding{
        environment_id: environment.id,
        kind: kind,
        application_id: application.id,
        schema: schema
      }
      |> Binding.changeset(%{resource_id: resource.id, used_at: now})
      |> Repo.insert()
      |> claimed(schema)
    end
  end

  # An own binding a person made, used for the first time: its resource must still be listed.
  defp first_used(binding, resource, now) do
    with {:ok, _listed} <- listed_now(resource),
         do: {:ok, binding |> Binding.changeset(%{used_at: now}) |> Repo.update!()}
  end

  defp listed_now(resource) do
    case current(resource) do
      {:ok, %Resource{listed: true} = listed} -> {:ok, listed}
      {:ok, %Resource{} = unlisted} -> {:error, {:not_listed, unlisted}}
      {:error, :not_found} -> {:error, :moved}
    end
  end

  @doc """
  Records that a deployment of `application_id` in `environment_id` had the data of its binding
  whose schema is `schema` ready, the first time it did (D-170): each later deployment says so, and
  a database outside the installation then gets no empty schema in its place. A binding that
  recorded it already keeps its first time.
  """
  @spec data_ready(Ecto.UUID.t(), Ecto.UUID.t(), String.t()) :: :ok
  def data_ready(application_id, environment_id, schema) do
    # The `where` makes it once: two nodes that see one deployment active keep the first time.
    {_count, nil} =
      Repo.update_all(
        from(b in Binding,
          where:
            b.application_id == ^application_id and b.environment_id == ^environment_id and
              b.schema == ^schema and is_nil(b.data_ready_at)
        ),
        set: [data_ready_at: DateTime.utc_now(:second)]
      )

    :ok
  end

  @doc """
  Where the register says the resource `name` is (D-196), as a deployment's `spec.data.location`
  carries it: `%{"provider" => "cloudnativepg"}` for an instance, and the provider with the
  `host`, `port` and `database` for a database outside the installation; nil for a name the
  register does not hold. The register refuses a list that moves a resource a binding names
  (D-187), so the place a deployment is given is the one its data was made at.
  """
  @spec location(String.t()) :: map() | nil
  def location(name) do
    case Repo.get_by(Resource, name: name) do
      nil -> nil
      %Resource{} = resource -> location_of(resource)
    end
  end

  @doc """
  A deployment's `spec.data`, `data`, with the place the register holds for its resource now as
  `location` (D-196), or as it is when the register does not hold the resource.
  """
  @spec located(map()) :: map()
  def located(%{"resource" => name} = data) do
    case location(name) do
      nil -> data
      location -> Map.put(data, "location", location)
    end
  end

  defp location_of(%Resource{provider: "external"} = resource),
    do: %{
      "provider" => "external",
      "host" => resource.host,
      "port" => resource.port,
      "database" => resource.database
    }

  defp location_of(%Resource{provider: provider}), do: %{"provider" => provider}

  @doc """
  Whether the binding of `application_id` in `environment_id` whose schema is `schema` still says
  that a deployment had its data ready (D-170): "Start again without data" forgets it
  (`data_dropped/2`).
  """
  @spec data_ready?(Ecto.UUID.t(), Ecto.UUID.t(), String.t()) :: boolean()
  def data_ready?(application_id, environment_id, schema) do
    Repo.exists?(
      from b in Binding,
        where:
          b.application_id == ^application_id and b.environment_id == ^environment_id and
            b.schema == ^schema and not is_nil(b.data_ready_at)
    )
  end

  defp claimed({:ok, binding}, _schema), do: {:ok, binding}

  # The unique index on the schema's name, and nothing else a changeset says of the schema.
  defp claimed(
         {:error, %Ecto.Changeset{errors: [schema: {_message, [constraint: :unique] ++ _}]}},
         schema
       ),
       do: {:error, {:schema_taken, schema}}

  defp claimed({:error, %Ecto.Changeset{} = changeset}, _schema), do: {:error, changeset}

  # #1691: a binding of its own that no deployment used yet makes a new schema too, which goes on
  # no resource the chart no longer lists; one in use keeps its data where it is (D-54).
  defp own_or_default(
         %Binding{used_at: nil, resource: %Resource{listed: false} = resource},
         _environment,
         _app,
         _kind
       ),
       do: {:error, {:not_listed, resource}}

  defp own_or_default(%Binding{resource: resource, schema: schema}, _environment, _app, _kind),
    do: {:ok, resource, schema}

  defp own_or_default(nil, environment, application, kind) do
    default =
      Repo.one(
        from b in Binding,
          where:
            b.environment_id == ^environment.id and b.kind == ^kind and is_nil(b.application_id),
          preload: :resource
      )

    case default do
      nil ->
        {:error, :unbound}

      # #1691: a new schema goes on no resource the chart no longer lists; an environment made
      # from a template copies its default as it is.
      %Binding{resource: %Resource{listed: false} = resource} ->
        {:error, {:not_listed, resource}}

      %Binding{resource: resource} ->
        new_schema(resource, schema_name(application, environment.name), application)
    end
  end

  defp new_schema(resource, schema, application) do
    cond do
      String.length(schema) > @max_schema_length ->
        {:error, {:schema_too_long, schema}}

      reserved?(schema) ->
        {:error, {:schema_reserved, schema}}

      Repo.exists?(from b in Binding, where: b.schema == ^schema) ->
        {:error, {:schema_taken, schema}}

      (elsewhere = too_long_elsewhere(application)) != [] ->
        {:error, {:schema_too_long_elsewhere, elsewhere}}

      true ->
        {:ok, resource, schema}
    end
  end

  defp resolved_side(environment, resource) do
    if resource.serves == serves(environment),
      do: :ok,
      else: {:error, {:across_the_line, resource}}
  end

  @doc """
  Whether `resource` runs the PostgreSQL major version a manifest asks for: `"16"` for exactly 16,
  `">= 16"` for 16 or later, nil for any.

      iex> Ehos.Resources.runs?(%Ehos.Resources.Resource{version: 17}, ">= 16")
      true
      iex> Ehos.Resources.runs?(%Ehos.Resources.Resource{version: 17}, "16")
      false
  """
  @spec runs?(Resource.t(), String.t() | nil) :: boolean()
  def runs?(%Resource{}, nil), do: true

  def runs?(%Resource{version: version}, asks) do
    case Regex.run(~r/\A(>= ?)?([1-9][0-9]{0,2})\z/, asks) do
      [_all, "", major] -> version == String.to_integer(major)
      [_all, _at_least, major] -> version >= String.to_integer(major)
      nil -> false
    end
  end

  defp permitted(%Scope{via: :release}), do: :ok

  defp permitted(scope) do
    if manage?(scope), do: :ok, else: {:error, :forbidden}
  end

  # D-58: a binding is made while the environment's row is share-locked and found not removed, so
  # a removal waits for it or is seen by it.
  defp locked(%Environment{id: id}) do
    case Environments.lock_current(id, :share) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end

  # FOR SHARE until the binding commits: a register that marks the resource not listed waits for
  # it, or is seen by it (#1691).
  defp current(%Resource{id: id}) do
    case Repo.one(from r in Resource, where: r.id == ^id, lock: "FOR SHARE") do
      nil -> {:error, :not_found}
      resource -> {:ok, resource}
    end
  end

  # #1691: a resource the chart no longer lists is bound nowhere new by a person. An environment
  # template's default is copied to a new environment as it is, and gets no schema there:
  # `own_or_default/4` and `claim/5` refuse it.
  defp still_listed(%Resource{listed: true, gone: true}), do: {:error, :gone}
  defp still_listed(%Resource{listed: true}), do: :ok
  defp still_listed(%Resource{}), do: {:error, :not_listed}

  # D-57: a production environment binds only a resource serving production, any other only one
  # serving non-production; a resource whose class is not set binds nowhere.
  defp on_its_side(_environment, %Resource{serves: nil}), do: {:error, :not_classified}

  defp on_its_side(environment, %Resource{serves: serves}) do
    if serves == serves(environment), do: :ok, else: {:error, :across_the_line}
  end

  defp fits(schema) do
    cond do
      String.length(schema) > @max_schema_length -> {:error, :schema_too_long}
      reserved?(schema) -> {:error, :schema_reserved}
      true -> :ok
    end
  end

  defp fits_elsewhere(%Application{name: name}) do
    case too_long_elsewhere(name) do
      [] ->
        :ok

      names ->
        {:error, :schema_too_long_elsewhere, details: listed_details("environments", names)}
    end
  end

  # PostgreSQL reserves `pg_` for its own schemas and roles, and every database has
  # `information_schema`.
  defp reserved?(schema),
    do: String.starts_with?(schema, "pg_") or schema == "information_schema"

  defp unused(%Binding{used_at: %DateTime{}}), do: {:error, :used}
  defp unused(_binding), do: :ok

  defp locked_binding(environment, kind, application_id) do
    query =
      from b in Binding,
        where: b.environment_id == ^environment.id and b.kind == ^kind,
        lock: "FOR UPDATE"

    query =
      if application_id,
        do: where(query, [b], b.application_id == ^application_id),
        else: where(query, [b], is_nil(b.application_id))

    Repo.one(query)
  end

  defp binding_scope(%Binding{application_id: nil}), do: :platform

  defp binding_scope(%Binding{application_id: application_id, environment_id: environment_id}),
    do: {:application, application_id, environment_id}

  # A binding to another resource than before says which; one to the same says nothing moved.
  defp moved(%{"resource" => current} = details, %Binding{resource_id: previous}) do
    case Repo.get(Resource, previous) do
      %Resource{name: name} when name != current -> Map.put(details, "previous", name)
      _same_or_gone -> details
    end
  end

  defp moved(details, nil), do: details

  defp binding_details(environment, resource, schema) do
    %{
      "environment_id" => environment.id,
      "environment" => environment.name,
      "kind" => resource.kind,
      "resource" => resource.name
    }
    |> then(&if(schema, do: Map.put(&1, "schema", schema), else: &1))
  end

  defp details(%Resource{} = resource) do
    resource
    |> registered_details()
    |> Map.merge(%{"resource_id" => resource.id, "name" => resource.name})
    |> then(
      &if(resource.serves, do: Map.put(&1, "serves", Atom.to_string(resource.serves)), else: &1)
    )
  end

  # What the chart gives a resource, with its location only where it has one (D-170).
  defp registered_details(%Resource{} = resource) do
    resource
    |> Map.take(@registered)
    |> Enum.reject(fn {field, value} ->
      (field in @location and is_nil(value)) or (field == :gone and value == false)
    end)
    |> Map.new(fn {field, value} -> {Atom.to_string(field), value} end)
  end
end
