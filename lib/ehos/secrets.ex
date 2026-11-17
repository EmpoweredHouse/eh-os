defmodule Ehos.Secrets do
  @moduledoc """
  Sets, rotates, lists and deletes the secrets people supply for an application (D-99, D-103),
  kept in OpenBao, and never read back by anyone (FM-24).

  A secret is an application's, `where` it applies:

    * `{:environment, name}` — in that environment, at `{:application, app, env}`;
    * `{:template, name}` — as that template's default for the application, at
      `{:application, app}`, which an ephemeral environment made from it resolves to when it has
      no value of its own.

  Setting and deleting need `ehos.secret.manage` there. Listing needs it, or
  `ehos.application.deploy`, since a deployer sees what is missing before a deployment is refused
  for it. A value passes through `set/5` once, to OpenBao, and is kept in no row, assign or log;
  what is recorded is the secret's name, where, and the version OpenBao gave.

  What a setting and a deletion mean for the deployments that use a secret, moving them to its
  new version and refusing to delete one in use, is `Ehos.Deployments`' (`set_secret/5`,
  `set_secret_guarded/5`, `delete_secret/4`), which call `set/5`, `set_guarded/5` and `delete/5`
  here: every caller goes through them.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Agents,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.Repo
    ],
    exports: [Secret]

  import Ecto.Query

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Cluster.SecretStore
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template, Templates}
  alias Ehos.Repo
  alias Ehos.Secrets.{Deletion, Secret, Version}

  @manage "ehos.secret.manage"
  @deploy "ehos.application.deploy"
  @max_value_bytes 65_536
  # OpenBao keeps as many versions of a path (D-99); EHOS keeps a row for no more.
  @kept_versions 1000
  # A list shows the newest versions of each secret.
  @listed_versions 10
  # The most queued paths one purge deletes; the poller's next pass takes the rest.
  @purged_at_once 100

  @typedoc "Where a secret applies: an environment, or a template's default."
  @type where :: {:environment, String.t()} | {:template, String.t()}

  @typedoc """
  What `delete/5` asks before it deletes: the ids of the deployments that may be in force and
  resolve to a secret's path (D-103).
  """
  @type using :: (String.t() -> [Ecto.UUID.t()])

  @typedoc "Why a call was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :secrets_unavailable
          | {:invalid, String.t(), String.t()}
          | {:in_use, [Ecto.UUID.t()]}

  @typedoc "A secret as it is listed: never its value."
  @type listed :: %{
          name: String.t(),
          version: pos_integer(),
          versions: [%{version: pos_integer(), set_by: String.t() | nil, set_at: DateTime.t()}],
          updated_at: DateTime.t()
        }

  @doc "The largest value, in bytes."
  @spec max_value_bytes() :: pos_integer()
  def max_value_bytes, do: @max_value_bytes

  @doc """
  The secrets of `application` `where`, newest change first, each with its newest versions: who
  set each and when. Never a value.
  """
  @spec list(Scope.t() | nil, String.t(), where()) :: {:ok, [listed()]} | {:error, refusal()}
  def list(scope, application, where) do
    given = given(application, where)

    with {:ok, app, place, at} <- found(scope, application, where, "secret.read", given),
         :ok <- may(scope, [@manage, @deploy], at, "secret.read", given) do
      {:ok, listed(app, place)}
    end
  end

  @doc """
  Sets `name` for `application` `where` to `value`: a new version in OpenBao, the first if there
  was none, recorded without the value. It moves no deployment: `Ehos.Deployments.set_secret/5`
  sets a secret through it and then moves the deployments in force given it unpinned to the new
  version (D-99, FM-25). Setting through this function alone leaves those deployments on the old
  version until the poller's pass moves them, so every caller sets through `Ehos.Deployments`.
  """
  @spec set(Scope.t() | nil, String.t(), where(), String.t(), term()) ::
          {:ok, %{secret: Secret.t(), version: pos_integer()}} | {:error, refusal()}
  def set(scope, application, where, name, value) do
    given = given(application, where) |> Map.put("name", Audit.given(name))

    with {:ok, app, place, at} <- found(scope, application, where, "secret.set", given),
         :ok <- may(scope, [@manage], at, "secret.set", given),
         entry = [capability: @manage, scope: at, details: given],
         :ok <- valid(scope, entry, name, value) do
      decided = fn -> set_decided(scope, {app, place, at}, name, value) end

      scope
      |> Audit.decide("secret.set", entry, decided, bounded: true)
      |> told_forbidden()
    end
  end

  @doc """
  `set/5` for a caller that answers a person: an exception, an exit or a throw inside it, whose
  report could carry the value, is logged by its kind or module alone and answered
  `{:error, :secrets_unavailable}`, as OpenBao not answering is (#506). A decision an older
  release refuses while an upgrade rolls out (`Ehos.Audit.NewerDatabase`) is raised again. It
  moves no deployment either: the console and EHOS's API set through
  `Ehos.Deployments.set_secret_guarded/5`, which calls it and then moves them.
  """
  @spec set_guarded(Scope.t() | nil, String.t(), where(), String.t(), term()) ::
          {:ok, %{secret: Secret.t(), version: pos_integer()}} | {:error, refusal()}
  def set_guarded(scope, application, where, name, value) do
    set(scope, application, where, name, value)
  rescue
    # #1593: it carries no value, and nothing is recorded: answered as every decision an older
    # release refuses while an upgrade rolls out. A version written to OpenBao before the second
    # check stays there, unrecorded, so no deployment is given it.
    refused in Ehos.Audit.NewerDatabase ->
      reraise refused, __STACKTRACE__

    exception ->
      log_crash("Setting a secret failed", exception, __STACKTRACE__)
      {:error, :secrets_unavailable}
  catch
    kind, _reason ->
      log_crash("Setting a secret failed", kind, __STACKTRACE__)
      {:error, :secrets_unavailable}
  end

  @doc """
  Logs a crash where a secret's value may be among the arguments: the exception's module, or the
  kind of an exit or a throw, never its message or reason, and the stacktrace with each frame's
  arguments replaced by their count, so the file and line say where it was (#506).
  """
  @spec log_crash(String.t(), Exception.t() | :exit | :throw | :error, Exception.stacktrace()) ::
          :ok
  def log_crash(what, kind_or_exception, stacktrace) do
    kind =
      case kind_or_exception do
        %{__exception__: true, __struct__: module} -> inspect(module)
        kind -> to_string(kind)
      end

    frames =
      Enum.map(stacktrace, fn
        {module, function, arguments, location} when is_list(arguments) ->
          {module, function, length(arguments), location}

        {function, arguments, location} when is_list(arguments) ->
          {function, length(arguments), location}

        frame ->
          frame
      end)

    Logger.error("#{what}: #{kind}\n" <> Exception.format_stacktrace(frames))
  end

  @doc """
  The environments a setting of `secret` moves deployments in, which its setter may manage there:
  the environment's, or the ephemeral environments made from its template, not removed.
  """
  @spec where_set(Secret.t()) :: [Ecto.UUID.t()]
  def where_set(%Secret{environment_id: id}) when not is_nil(id), do: [id]

  def where_set(%Secret{template_id: id}) do
    Repo.all(
      from e in Environment,
        where: e.template_id == ^id and e.type == :ephemeral and is_nil(e.removed_at),
        select: e.id
    )
  end

  # Logged in to OpenBao first, once, so the locks wait on no login. Then the bindings' lock, shared,
  # and the setter's capability asked again; the place's row, shared, so it is not removed
  # meanwhile, and the path's lock, so a deletion of the same path waits; then OpenBao, then the
  # rows.
  defp set_decided(scope, {app, place, at}, name, value) do
    path = path(app, place, name)

    with {:ok, session} <- session(),
         :ok <- still_may(scope, at),
         %{} <- held(place) || {:error, :not_found},
         :ok <- lock_path(path),
         :ok <- cleared(session, path),
         {:ok, version} <- written(session, path, value) do
      secret = recorded(scope, app, place, name, path, version)
      {:ok, %{secret: secret, version: version}, details: %{"version" => version}}
    end
  end

  # A path still queued for deletion is a removed secret's: its values go before a new one is
  # written, so no version of the new one is an old one's value.
  defp cleared(session, path) do
    cond do
      not Repo.exists?(from d in Deletion, where: d.path == ^path) ->
        :ok

      SecretStore.current().delete(session, path) == :ok ->
        Repo.delete_all(from d in Deletion, where: d.path == ^path)
        :ok

      true ->
        {:error, :secrets_unavailable}
    end
  end

  defp held(%Environment{id: id}), do: Environments.lock_current(id, :share)

  defp held(%Template{id: id}),
    do:
      Repo.one(from t in Template, where: t.id == ^id and is_nil(t.removed_at), lock: "FOR SHARE")

  # One path at a time, across setting it, deleting it and purging it, for the transaction. In a
  # key space of its own: a path is a person's choice, and its hash alone could be another lock's
  # key (Ehos.Authority's).
  defp lock_path(path) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext('ehos.secret_path'), hashtext($1))", [
        path
      ])

    :ok
  end

  defp session do
    case SecretStore.current().session() do
      {:ok, session} -> {:ok, session}
      {:error, :unavailable} -> {:error, :secrets_unavailable}
    end
  end

  # Checked before OpenBao is asked; recorded as `invalid` with the field up to the bound of a
  # refusal in a decision (D-169), and told with its rule.
  defp valid(scope, entry, name, value) do
    case invalid(name, value) do
      nil ->
        :ok

      {field, rule} ->
        entry = Keyword.update!(entry, :details, &Map.put(&1, "field", field))

        _recorded =
          Audit.recordable_refusal?(scope, "secret.set", :decision) and
            Audit.refused(scope, "secret.set", :invalid, entry)

        {:error, {:invalid, field, rule}}
    end
  end

  @doc """
  Removes `template`, as `Ehos.Environments.Templates.remove/3` decides it: refused as `:in_use`
  while a secret is its application's default there, which is deleted first by its own decision
  (#503).
  """
  @spec remove_template(Scope.t() | nil, Template.t()) ::
          {:ok, Template.t()} | {:error, Templates.refusal()}
  def remove_template(scope, %Template{} = template),
    do: Templates.remove(scope, template, &template_secrets/1)

  defp template_secrets(template_id) do
    if Repo.exists?(from s in Secret, where: s.template_id == ^template_id),
      do: ["secrets"],
      else: []
  end

  @doc """
  Deletes `name` for `application` `where`, with every version, in EHOS and in OpenBao. Refused
  while a deployment that may be in force resolves to it, pinned or not (D-103): `using` gives
  the ids of those deployments for a secret's path, and is asked inside the deletion, under the
  path's lock. Its guarantee is only as good as `using`: the console, EHOS's API and every other
  caller delete through `Ehos.Deployments.delete_secret/4`, which gives it.
  """
  @spec delete(Scope.t() | nil, String.t(), where(), String.t(), using()) ::
          {:ok, Secret.t()} | {:error, refusal()}
  def delete(scope, application, where, name, using) when is_function(using, 1) do
    given = given(application, where) |> Map.put("name", Audit.given(name))

    with {:ok, app, place, at} <- found(scope, application, where, "secret.delete", given),
         :ok <- may(scope, [@manage], at, "secret.delete", given) do
      entry = [capability: @manage, scope: at, details: given]

      decided = fn -> delete_decided(scope, {app, place, at}, name, using) end

      scope
      |> Audit.decide("secret.delete", entry, decided, bounded: true)
      |> told_forbidden()
      |> purged()
    end
  end

  # The row goes, and its path is queued: OpenBao deletes the values once this has committed.
  # Under the place's row, shared, as a setting is: a teardown, which holds it to update, queues
  # the same paths and deletes the same rows, and the two would otherwise wait on each other.
  defp delete_decided(scope, {app, place, at}, name, using) do
    with :ok <- still_may(scope, at),
         %{} <- held(place) || {:error, :not_found},
         :ok <- lock_path(path(app, place, name)),
         %Secret{} = secret <- locked(app, place, name) || {:error, :not_found},
         :ok <- unused(secret, using) do
      Repo.delete!(secret)
      :ok = queued([secret.path])
      {:ok, secret, details: %{"version" => secret.current_version}}
    end
  end

  defp purged({:ok, %Secret{path: path}} = result) do
    _ = purge([path])
    result
  end

  defp purged(result), do: result

  @doc false
  # Queues `paths` for deletion in OpenBao, in the transaction that deleted their secrets.
  @spec queued([String.t()]) :: :ok
  def queued([]), do: :ok

  def queued(paths) do
    now = DateTime.utc_now(:second)
    rows = for path <- paths, do: %{path: path, inserted_at: now}
    _ = Repo.insert_all(Deletion, rows, on_conflict: :nothing)
    :ok
  end

  @doc """
  Deletes the values of `paths`, queued once their secrets were deleted, in OpenBao, in one login:
  each under its path's lock, and only while no secret holds the path again. A path OpenBao does
  not take stays queued for `purge_pending/0`, and so do the paths after it: OpenBao that refuses
  one is not asked for the next. Returns the paths deleted.
  """
  @spec purge([String.t()]) :: [String.t()]
  def purge([]), do: []

  def purge(paths) do
    case SecretStore.current().session() do
      {:ok, session} -> paths |> Enum.reduce_while([], &purged(session, &1, &2)) |> Enum.reverse()
      {:error, :unavailable} -> []
    end
  end

  defp purged(session, path, deleted) do
    case purge_one(session, path) do
      :deleted -> {:cont, [path | deleted]}
      :kept -> {:cont, deleted}
      :failed -> {:halt, deleted}
    end
  end

  @doc """
  Deletes the values still queued, the oldest first and no more than #{@purged_at_once} of them: the
  poller's pass calls it (FM-29), and takes the rest on its next pass.
  """
  @spec purge_pending() :: [String.t()]
  def purge_pending, do: purge(pending(Deletion))

  @doc "Deletes the values still queued of the environment named `environment`, once it is removed."
  @spec purge_environment(String.t()) :: [String.t()]
  def purge_environment(environment) do
    prefix = SecretStore.environment_prefix(environment)
    purge(pending(from d in Deletion, where: fragment("starts_with(?, ?)", d.path, ^prefix)))
  end

  defp pending(query),
    do: Repo.all(from d in query, select: d.path, order_by: d.inserted_at, limit: @purged_at_once)

  defp purge_one(session, path) do
    result =
      Repo.transact(fn ->
        :ok = lock_path(path)

        cond do
          not Repo.exists?(from d in Deletion, where: d.path == ^path) ->
            {:ok, :kept}

          # Set again since: the path is a secret's once more, and its values stay.
          Repo.exists?(from s in Secret, where: s.path == ^path) ->
            Repo.delete_all(from d in Deletion, where: d.path == ^path)
            {:ok, :kept}

          SecretStore.current().delete(session, path) == :ok ->
            Repo.delete_all(from d in Deletion, where: d.path == ^path)
            {:ok, :deleted}

          true ->
            {:ok, :failed}
        end
      end)

    case result do
      {:ok, outcome} -> outcome
      _error -> :failed
    end
  end

  @typedoc """
  What a deployment is given of a secret its `ehos.yaml` declares (D-99): its name, the path of the
  value it resolved to in OpenBao, the version, the id of EHOS's row for that version, which no
  value set after a deletion shares though OpenBao numbers it the same, and whether `ehos.yaml`
  pinned it (FM-25).
  """
  @type resolved :: %{
          name: String.t(),
          path: String.t(),
          version: pos_integer(),
          version_id: Ecto.UUID.t(),
          pinned: boolean()
        }

  @doc """
  Resolves each secret `application` declares, for a deployment to `environment` (D-99): the
  environment's value, then, in an ephemeral environment, its template's default, in the version
  pinned or else the newest. `{:error, names}` names those with neither, or whose pinned version is
  not kept; `application` nil, one EHOS does not know yet, has none.

  With `lock: true`, inside a transaction, the secrets resolved are held, shared, for it: a
  deletion waits for it, and then finds the deployment that uses them (D-103). A preview resolves
  without.
  """
  @spec resolve(
          Application.t() | nil,
          Environment.t(),
          [Ehos.Applications.EhosYaml.Secret.t()],
          keyword()
        ) :: {:ok, [resolved()]} | {:error, [String.t()]}
  def resolve(application, environment, declared, opts \\ [])

  def resolve(_application, _environment, [], _opts), do: {:ok, []}

  def resolve(nil, _environment, declared, _opts), do: {:error, Enum.map(declared, & &1.name)}

  def resolve(%Application{} = application, %Environment{} = environment, declared, opts) do
    lock = Keyword.get(opts, :lock, false)
    names = Enum.map(declared, & &1.name)
    own = held_secrets(application, [environment_id: environment.id], names, lock)
    defaults = defaults(application, environment, names, lock)

    wanted =
      for secret <- declared,
          found = Map.get(own, secret.name) || Map.get(defaults, secret.name),
          do: {secret, found, secret.version || found.current_version}

    kept =
      kept_versions(Enum.map(wanted, fn {_secret, found, version} -> {found.id, version} end))

    resolved =
      for {secret, found, version} <- wanted,
          id = Map.get(kept, {found.id, version}),
          into: %{} do
        {secret.name,
         %{
           name: secret.name,
           path: found.path,
           version: version,
           version_id: id,
           pinned: secret.version != nil
         }}
      end

    case Enum.reject(names, &Map.has_key?(resolved, &1)) do
      [] -> {:ok, Enum.map(names, &Map.fetch!(resolved, &1))}
      unresolved -> {:error, unresolved}
    end
  end

  # D-98: only an ephemeral environment resolves to its template's defaults; production has no
  # template (FM-23).
  defp defaults(application, %Environment{type: :ephemeral, template_id: id}, names, lock)
       when not is_nil(id),
       do: held_secrets(application, [template_id: id], names, lock)

  defp defaults(_application, _environment, _names, _lock), do: %{}

  defp held_secrets(application, [{field, id}], names, lock) do
    query =
      from s in Secret,
        where: s.application_id == ^application.id and s.name in ^names,
        where: field(s, ^field) == ^id

    query
    |> then(&if(lock, do: lock(&1, "FOR SHARE"), else: &1))
    |> Repo.all()
    |> Map.new(&{&1.name, &1})
  end

  # The id of each version EHOS keeps, by its secret and number, in one query: a version beyond
  # what OpenBao keeps has no row, and is not resolved (D-99).
  defp kept_versions([]), do: %{}

  defp kept_versions(pairs) do
    {ids, versions} = Enum.unzip(pairs)
    ids = Enum.map(ids, &Ecto.UUID.dump!/1)

    Repo.all(
      from v in Version,
        where:
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::uuid[], ?::int[]))",
            v.secret_id,
            v.version,
            ^ids,
            ^versions
          ),
        select: {{v.secret_id, v.version}, v.id}
    )
    |> Map.new()
  end

  @doc "Whether OpenBao answers: a deployment that declares a secret waits for it (FM-29)."
  @spec available?() :: boolean()
  def available?, do: match?({:ok, _session}, SecretStore.current().session())

  @doc "Whether `scope` may set and delete `application`'s secrets in `environment`."
  @spec manageable?(Scope.t() | nil, Application.t(), Environment.t() | :application) :: boolean()
  def manageable?(scope, %Application{id: id}, %Environment{id: environment_id}),
    do: Authority.allowed?(principal(scope), @manage, {:application, id, environment_id})

  def manageable?(scope, %Application{id: id}, :application),
    do: Authority.allowed?(principal(scope), @manage, {:application, id})

  @doc """
  Whether `scope` may see which secrets `application` has in `environment`, or, given
  `:application`, as its templates' defaults.
  """
  @spec listable?(Scope.t() | nil, Application.t(), Environment.t() | :application) :: boolean()
  def listable?(scope, %Application{id: id}, %Environment{id: environment_id}),
    do: holds_either?(scope, {:application, id, environment_id})

  def listable?(scope, %Application{id: id}, :application),
    do: holds_either?(scope, {:application, id})

  defp holds_either?(scope, at),
    do: Enum.any?([@manage, @deploy], &Authority.allowed?(principal(scope), &1, at))

  @doc """
  How many applications keep secret defaults on each template that has any, by the template's id
  (#986): a template they are kept on cannot be removed until they are deleted.
  """
  @spec applications_by_template() :: %{Ecto.UUID.t() => pos_integer()}
  def applications_by_template do
    Repo.all(
      from s in Secret,
        where: not is_nil(s.template_id),
        group_by: s.template_id,
        select: {s.template_id, count(s.application_id, :distinct)}
    )
    |> Map.new()
  end

  @typedoc "The applications keeping secret defaults on a template, as `on_template/2` gives them."
  @type kept_on_template :: %{
          listed: [
            %{application: Application.t(), secrets: pos_integer(), manageable?: boolean()}
          ],
          others: non_neg_integer()
        }

  @doc "What `on_template/2` gives for a template no application keeps a default on."
  @spec none_kept() :: kept_on_template()
  def none_kept, do: %{listed: [], others: 0}

  @doc """
  The applications keeping secret defaults on `template` (#986), in the order of their name: each
  `scope` may list the secrets of (`listable?/3`), with how many it keeps there and whether `scope`
  may manage them; and how many others do, which are not named (D-82). Never a secret's name.
  """
  @spec on_template(Scope.t() | nil, Template.t()) :: kept_on_template()
  def on_template(scope, %Template{id: id} = template),
    do: scope |> on_templates([template]) |> Map.fetch!(id)

  @doc """
  `on_template/2` for each of `templates`, by its id (#988): one query for them all, and the
  reader's grants read once.
  """
  @spec on_templates(Scope.t() | nil, [Template.t()]) :: %{Ecto.UUID.t() => kept_on_template()}
  def on_templates(_scope, []), do: %{}

  def on_templates(scope, templates) do
    ids = Enum.map(templates, & &1.id)

    kept =
      Repo.all(
        from s in Secret,
          join: a in assoc(s, :application),
          where: s.template_id in ^ids,
          group_by: [s.template_id, a.id],
          order_by: a.name,
          select: {s.template_id, a, count(s.id)}
      )
      |> Enum.group_by(&elem(&1, 0), fn {_id, app, count} -> {app, count} end)

    # The reader's grants read once, not once for each application: `listable?/3` and
    # `manageable?/3` at `{:application, id}`, as `Ehos.Authority.scopes/2` holds them; and not at
    # all when no template holds a default, as most do not.
    {managed, listing} =
      if kept == %{} do
        {[], []}
      else
        managed = Authority.scopes(principal(scope), @manage)
        {managed, managed ++ Authority.scopes(principal(scope), @deploy)}
      end

    within? = fn held, app ->
      Enum.any?(held, &Authority.contains?(&1, {:application, app.id}))
    end

    Map.new(ids, fn id ->
      {listed, others} =
        Enum.split_with(Map.get(kept, id, []), fn {app, _count} -> within?.(listing, app) end)

      {id,
       %{
         listed:
           for {app, count} <- listed do
             %{application: app, secrets: count, manageable?: within?.(managed, app)}
           end,
         others: length(others)
       }}
    end)
  end

  @doc "Why a value is refused, for a person."
  @spec value_rule() :: String.t()
  def value_rule, do: "UTF-8 text of 1 to #{@max_value_bytes} bytes"

  # The application and where, looked up, and the scope a capability is asked at. A name that is
  # none is told only to someone who holds the capability over what would contain it (D-82's way).
  defp found(scope, application, where, action, given) when is_binary(application) do
    app = Applications.get_application_by_name(application)

    case {app, place(where)} do
      # D-98, #654: another application's ephemeral environment is a name that is none of this
      # one's, so naming one tells nothing of whether it exists.
      {%Application{} = app, %Environment{} = environment} ->
        if Environments.of_application?(environment, app.id),
          do: {:ok, app, environment, {:application, app.id, environment.id}},
          else: unknown(scope, app, action, given)

      {%Application{} = app, %Template{} = template} ->
        {:ok, app, template, {:application, app.id}}

      {app, _none} ->
        unknown(scope, app, action, given)
    end
  end

  defp found(scope, _application, _where, action, given),
    do: unknown(scope, nil, action, given)

  defp place({:environment, name}) when is_binary(name),
    do: Environments.get_environment_by_name(name)

  defp place({:template, name}) when is_binary(name), do: Templates.get_template_by_name(name)
  defp place(_where), do: nil

  defp unknown(scope, app, action, given) do
    at = if app, do: {:application, app.id}, else: :platform

    held =
      Authority.scopes(principal(scope), @manage) ++ Authority.scopes(principal(scope), @deploy)

    if Enum.any?(held, &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      refused(scope, action, capability: @manage, details: given)
    end
  end

  defp may(scope, capabilities, at, action, given) do
    if Enum.any?(capabilities, &Authority.allowed?(principal(scope), &1, at)) do
      :ok
    else
      refused(scope, action, capability: hd(capabilities), scope: at, details: given)
    end
  end

  # D-145, D-169: a caller looping on what it may not read, set or delete is refused all the
  # same, unrecorded past its bound, so it cannot fill the record.
  defp refused(scope, action, entry) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, :missing_capability, entry)

    {:error, :forbidden}
  end

  # D-47: asked again in the decision, under the bindings' lock, taken before any other, so a
  # binding removed since `may/5` asked, or being removed, is seen (#553).
  defp still_may(scope, at) do
    :ok = Authority.lock_bindings(:shared)

    if Authority.allowed?(principal(scope), @manage, at),
      do: :ok,
      else: {:error, :missing_capability}
  end

  # Recorded as `may/5` records it, and told as it tells it.
  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result

  # The field a setting breaks a rule of, and the rule, or nil; checked before OpenBao is asked.
  defp invalid(name, value) do
    cond do
      not Secret.name_valid?(name) -> {"name", Secret.name_rule()}
      not valid_value?(value) -> {"value", value_rule()}
      true -> nil
    end
  end

  defp valid_value?(value),
    do: is_binary(value) and byte_size(value) in 1..@max_value_bytes//1 and String.valid?(value)

  defp path(app, %Environment{name: environment}, name),
    do: SecretStore.environment_path(environment, app.name, name)

  defp path(app, %Template{name: template}, name),
    do: SecretStore.template_path(template, app.name, name)

  defp written(session, path, value) do
    case SecretStore.current().write(session, path, value) do
      {:ok, version} -> {:ok, version}
      {:error, :unavailable} -> {:error, :secrets_unavailable}
    end
  end

  # The secret's row with the version OpenBao gave, made or moved on, and the version's own row.
  # Two settings at once each write a version; the row keeps the higher.
  defp recorded(scope, app, place, name, path, version) do
    attrs =
      %{application_id: app.id, name: name, path: path, current_version: version}
      |> Map.merge(placed(place))

    secret =
      %Secret{}
      |> Secret.changeset(attrs)
      |> Repo.insert!(
        on_conflict:
          from(s in Secret,
            update: [
              set: [
                current_version:
                  fragment("GREATEST(?, EXCLUDED.current_version)", s.current_version),
                updated_at: fragment("EXCLUDED.updated_at")
              ]
            ]
          ),
        conflict_target: :path,
        returning: true
      )

    Repo.insert!(%Version{secret_id: secret.id, version: version, set_by_id: principal(scope).id})

    # Beyond what OpenBao keeps, a version's row describes a value that is gone.
    Repo.delete_all(
      from v in Version,
        where:
          v.secret_id == ^secret.id and v.version <= ^(secret.current_version - @kept_versions)
    )

    secret
  end

  defp placed(%Environment{id: id}), do: %{environment_id: id}
  defp placed(%Template{id: id}), do: %{template_id: id}

  defp locked(app, place, name) do
    query =
      from s in Secret,
        where: s.application_id == ^app.id and s.name == ^name,
        lock: "FOR UPDATE"

    query
    |> where_placed(place)
    |> Repo.one()
  end

  defp where_placed(query, %Environment{id: id}), do: where(query, [s], s.environment_id == ^id)
  defp where_placed(query, %Template{id: id}), do: where(query, [s], s.template_id == ^id)

  # D-103: a deployment that may be in force keeps every value it resolved: its spec names each
  # secret's path, pinned or not. The refusal names the deployments found here, under the path's
  # lock (#1318); the record keeps `in_use` and the path.
  defp unused(%Secret{path: path}, using) do
    case using.(path) do
      [] -> :ok
      deployments -> {:error, {:in_use, deployments}, details: %{"path" => path}}
    end
  end

  defp listed(app, place) do
    secrets =
      from(s in Secret,
        where: s.application_id == ^app.id,
        order_by: [desc: s.updated_at, asc: s.name]
      )
      |> where_placed(place)
      |> Repo.all()

    versions = newest_versions(Enum.map(secrets, & &1.id))
    names = who(Enum.flat_map(versions, fn {_id, listed} -> Enum.map(listed, & &1.set_by_id) end))

    Enum.map(secrets, fn secret ->
      %{
        name: secret.name,
        version: secret.current_version,
        updated_at: secret.updated_at,
        versions:
          Enum.map(Map.get(versions, secret.id, []), fn version ->
            %{
              version: version.version,
              set_by: Map.get(names, version.set_by_id),
              set_at: version.inserted_at
            }
          end)
      }
    end)
  end

  # The newest versions of each secret, by its id, newest first: counted in the query, since a
  # secret keeps up to #{@kept_versions}.
  defp newest_versions([]), do: %{}

  defp newest_versions(ids) do
    ranked =
      from v in Version,
        where: v.secret_id in ^ids,
        windows: [newest: [partition_by: v.secret_id, order_by: [desc: v.version]]],
        select: %{
          secret_id: v.secret_id,
          version: v.version,
          set_by_id: v.set_by_id,
          inserted_at: v.inserted_at,
          rank: over(row_number(), :newest)
        }

    from(r in subquery(ranked),
      where: r.rank <= ^@listed_versions,
      order_by: [asc: r.secret_id, desc: r.version]
    )
    |> Repo.all()
    |> Enum.group_by(& &1.secret_id)
  end

  # Who set each version, as the console names a principal: a person's email, an agent's name.
  defp who([]), do: %{}

  defp who(ids) do
    ids = Enum.uniq(ids)

    people =
      Repo.all(from p in Ehos.Accounts.Person, where: p.id in ^ids, select: {p.id, p.email})

    agents = Repo.all(from a in Ehos.Agents.Agent, where: a.id in ^ids, select: {a.id, a.name})
    Map.new(people ++ agents)
  end

  defp given(application, {kind, name}) when kind in [:environment, :template],
    do: %{"application" => Audit.given(application), Atom.to_string(kind) => Audit.given(name)}

  defp given(application, _where), do: %{"application" => Audit.given(application)}

  defp principal(scope), do: scope && scope.person
end
