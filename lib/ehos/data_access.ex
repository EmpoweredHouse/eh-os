defmodule Ehos.DataAccess do
  @moduledoc """
  Opens, lists and ends a person's database sessions on an application's data (D-116, D-171):
  the one function the console, EHOS's API and `ehosctl` share.

  Opening one decides it in D-116's order: the caller is a person; they hold `ehos.data.read`, or
  `ehos.data.write` for writing, at the application × environment, and in a production
  environment from a binding there by name (D-149); they have no other session open there; they
  opened fewer than 10 in the last hour; and the instance's sessions, with this one, take no
  more than its sessions' share of connections, each counted at its role's limit of 3 (D-149).
  It keeps the session and records it as `data.session.open` under one lock, then, outside it,
  writes its `EhosSession` and waits for the operator to say the role is applied. Past a bound
  longer than CloudNativePG's 30 seconds, the session is ended, recorded so, and refused
  (D-177). The request carries the verifier of a password the person's client made, never a
  password; EHOS keeps it until the session ends, and asks OpenBao nothing.

  Ending one sets its object's end to now and records `data.session.end`. Its person may end it,
  and so may whoever holds `ehos.role_binding.manage` at a scope that contains it. The
  governance plane deletes the object once the operator says its role is dropped
  (`observed/1`), and the session counts in its instance's share until then.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.Resources
    ],
    exports: [Session, Watch]

  import Ecto.Query, warn: false

  require Logger

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.DataAccess.{Cluster, Session, Watch}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Resources.Resource

  @read Authority.capability!("ehos.data.read")
  @write Authority.capability!("ehos.data.write")
  @manage Authority.capability!("ehos.role_binding.manage")

  # D-116: eight hours at most, unless the chart sets less.
  @default_max_ttl 28_800
  # D-116: a session lasts an hour unless asked otherwise, and at least a minute.
  @default_ttl 3_600
  @min_ttl 60
  # The user's decision on #1606: each opening costs the instance a reconcile of its roles.
  @per_hour 10
  # D-171: a session's role takes at most 3 connections, which its instance's share counts.
  @connections_per_session 3
  # D-149: a session's key, as the kind's schema takes it.
  @public_key ~r/\A[A-Za-z0-9+\/]+={0,2}\z/
  @max_public_key 1_024
  # The governance plane's clock and the API server's may differ: an end at the ceiling is written
  # this much inside it, which the admission policy measures from the object's creation.
  @clock_margin 10
  # An object or a row the other has not caught up with yet is left alone this long: a row commits
  # before its object is written, and an object may outlive a create that timed out.
  @settle_seconds 60
  # An arbitrary key for PostgreSQL's advisory locks, "EHDA" in ASCII, with what each names.
  @lock 0x45484441
  @role_alphabet ~c"abcdefghijklmnopqrstuvwxyz0123456789"

  @typedoc "Why a call was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_a_person
          | :already_open
          | :already_ended
          | :too_many_sessions
          | :instance_full
          | :no_database
          | :outside_installation
          | :not_applied
          | :cluster_refused
          | :ehos_unavailable
          | {:session_refused, String.t()}
          | {:invalid, String.t(), String.t()}

  @typedoc """
  What opening a session asks for, as the API's body says it: `"level"`, `"read"` or `"write"`;
  `"verifier"`, the SCRAM-SHA-256 verifier of the password the client made; `"publicKey"`, the
  session's public key in base64 (D-149); and optionally `"ttl"`, its lifetime in seconds.
  """
  @type request :: %{optional(String.t()) => term()}

  @doc "The most sessions a person opens in an hour, whatever happened to them."
  @spec per_hour() :: pos_integer()
  def per_hour, do: @per_hour

  @doc "The connections a session counts for in its instance's share: its role's limit (D-171)."
  @spec connections_per_session() :: pos_integer()
  def connections_per_session, do: @connections_per_session

  @doc """
  The longest a session may last, in seconds: the chart's `dataAccess.maxSessionTtl`, as
  `config/runtime.exs` read it with `from_env!/1`.
  """
  @spec max_ttl() :: pos_integer()
  def max_ttl,
    do: :ehos |> Elixir.Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:max_session_ttl)

  @doc """
  The settings `EHOS_DATA_ACCESS` gives: `{"maxSessionTtl": <seconds>}`, from one hour to eight,
  eight when it is unset. Raises `ArgumentError` on anything else, so the governance plane does
  not start on a ceiling it cannot read.
  """
  @spec from_env!(%{String.t() => String.t()}) :: [max_session_ttl: pos_integer()]
  def from_env!(env) do
    case Jason.decode(env["EHOS_DATA_ACCESS"] || "{}") do
      {:ok, %{"maxSessionTtl" => ttl}}
      when is_integer(ttl) and ttl in 3_600..@default_max_ttl//1 ->
        [max_session_ttl: ttl]

      {:ok, map} when map == %{} ->
        [max_session_ttl: @default_max_ttl]

      _other ->
        raise ArgumentError,
              "EHOS_DATA_ACCESS: maxSessionTtl must be a whole number of seconds from 3600 to 28800"
    end
  end

  ## Opening

  @doc """
  Opens a database session for the person in `scope` on `application` in `environment`, both by
  name, as `request` asks, and answers once its role is applied, with the session.

  A refusal is recorded and writes no object. A session whose object the cluster does not take is
  ended, recorded so, and refused `:cluster_refused`. A session whose role is not applied within the
  watch's bound, or that the operator ends before it applies, is ended and recorded so, and
  refused `:not_applied` or `{:session_refused, message}`. `opts` takes `watch:`, the
  `Ehos.DataAccess.Watch` to wait through, `Ehos.DataAccess.Watch` unless given.
  """
  @spec open(Scope.t() | nil, String.t(), String.t(), request(), keyword()) ::
          {:ok, Session.t()} | {:error, refusal()}
  def open(scope, application, environment, request, opts \\ []) when is_map(request) do
    watch = Keyword.get(opts, :watch, Watch)
    given = given(application, environment, request)

    with {:ok, app, env} <- found(scope, application, environment, "data.session.open", given),
         {:ok, person} <- person(scope, "data.session.open", given),
         at = {:application, app.id, env.id},
         # The capability first: a level that is not one is told only to whoever may open there.
         :ok <- may(scope, person, asked_capability(request), env, at, given),
         {:ok, level, capability} <- level(scope, request, given),
         entry = [capability: capability, scope: at, subject_id: person.id, details: given],
         {:ok, asked} <- valid(scope, entry, request, level) do
      decided = fn -> open_decided(person, app, env, capability, asked) end

      # D-145: a person looping on a refusal is refused all the same, unrecorded past its bound.
      watch
      |> Watch.admitted(person.id, fn ->
        Audit.decide(scope, "data.session.open", entry, decided, bounded: true)
      end)
      |> admitted()
      |> told_forbidden()
      |> written(app, env)
      |> waited(watch)
    end
  end

  defp admitted(:unavailable), do: {:error, :ehos_unavailable}
  defp admitted(result), do: result

  defp open_decided(person, app, env, capability, asked) do
    at = {:application, app.id, env.id}

    with :ok <- still_may(person, capability, env, at),
         :ok <- locked(app.id, env.id, person.id),
         {:ok, resource} <- instance(env, app),
         :ok <- locked_instance(resource),
         :ok <- none_open(person, app, env),
         :ok <- within_hour(person),
         :ok <- room(resource) do
      session = inserted(person, app, env, resource, asked)

      {:ok, session,
       details: %{
         "role" => session.role,
         "resource" => resource.name,
         "expires_at" => DateTime.to_iso8601(session.expires_at)
       }}
    end
  end

  defp found(scope, application, environment, action, given) do
    with %Application{} = app <- named_application(application),
         %Environment{} = env <- named_environment(environment) do
      {:ok, app, env}
    else
      _missing -> unknown(scope, action, given)
    end
  end

  defp named_application(name) when is_binary(name),
    do: Applications.get_application_by_name(name)

  defp named_application(_name), do: nil

  defp named_environment(name) when is_binary(name),
    do: Environments.get_environment_by_name(name)

  defp named_environment(_name), do: nil

  # Whoever may open or manage sessions somewhere is told what is missing; anyone else is refused,
  # so a name is not confirmed to someone who may see nothing of it.
  defp unknown(scope, action, given) do
    principal = principal(scope)

    if Enum.any?([@read, @manage], &(Authority.scopes(principal, &1) != [])) do
      _recorded =
        Audit.recordable_refusal?(scope, action, :decision) and
          Audit.refused(scope, action, :not_found, details: given)

      {:error, :not_found}
    else
      refused(scope, action, capability: @read, details: given)
    end
  end

  # D-116: a session is a person's; an agent or a deployment identity is refused.
  defp person(%Scope{person: %Person{} = person}, _action, _given), do: {:ok, person}

  defp person(%Scope{person: %{}} = scope, action, given) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, :not_a_person, capability: @read, details: given)

    {:error, :not_a_person}
  end

  defp person(scope, action, given), do: refused(scope, action, capability: @read, details: given)

  defp asked_capability(%{"level" => "write"}), do: @write
  defp asked_capability(_request), do: @read

  defp level(_scope, %{"level" => "read"}, _given), do: {:ok, :read, @read}
  defp level(_scope, %{"level" => "write"}, _given), do: {:ok, :write, @write}

  defp level(scope, _request, given),
    do: invalid(scope, [capability: @read, details: given], "level", "read or write")

  defp may(scope, person, capability, env, at, given) do
    if holds?(person, capability, env, at),
      do: :ok,
      else: refused(scope, "data.session.open", capability: capability, scope: at, details: given)
  end

  # D-47: asked again under the bindings' lock, taken first, so a binding removed since `may/6`
  # asked, or being removed, is seen (#553).
  defp still_may(person, capability, env, at) do
    :ok = Authority.lock_bindings(:shared)

    if holds?(person, capability, env, at), do: :ok, else: {:error, :missing_capability}
  end

  # D-149: in production, only a binding at that application × environment counts.
  defp holds?(person, capability, %Environment{type: :production}, at),
    do: Authority.allowed_by_name?(person, capability, at)

  defp holds?(person, capability, %Environment{}, at),
    do: Authority.allowed?(person, capability, at)

  defp valid(scope, entry, request, level) do
    with {:ok, ttl} <- ttl(request["ttl"]),
         :ok <- verifier(request["verifier"]),
         :ok <- public_key(request["publicKey"]) do
      {:ok,
       %{
         level: level,
         ttl: ttl,
         verifier: request["verifier"],
         public_key: request["publicKey"]
       }}
    else
      {:invalid, field, rule} -> invalid(scope, entry, field, rule)
    end
  end

  defp ttl(nil), do: {:ok, min(@default_ttl, max_ttl())}

  defp ttl(ttl) when is_integer(ttl) do
    if ttl in @min_ttl..max_ttl()//1,
      do: {:ok, ttl},
      else: {:invalid, "ttl", ttl_rule()}
  end

  defp ttl(_ttl), do: {:invalid, "ttl", ttl_rule()}

  defp ttl_rule, do: "a whole number of seconds from #{@min_ttl} to #{max_ttl()}"

  # D-171: exactly a SCRAM-SHA-256 verifier, nothing before or after it; a password in clear would
  # be hashed by CloudNativePG as one.
  defp verifier(value) do
    if Ehos.Cluster.scram_verifier?(value),
      do: :ok,
      else:
        {:invalid, "verifier",
         "a SCRAM-SHA-256 verifier of the password your client made, never the password"}
  end

  defp public_key(value) do
    if is_binary(value) and byte_size(value) in 1..@max_public_key//1 and
         Regex.match?(@public_key, value),
       do: :ok,
       else:
         {:invalid, "publicKey", "the session's public key in base64, at most 1024 characters"}
  end

  defp invalid(scope, entry, field, rule) do
    _recorded =
      Audit.recordable_refusal?(scope, "data.session.open", :decision) and
        Audit.refused(scope, "data.session.open", :invalid,
          capability: entry[:capability],
          scope: entry[:scope],
          details: Map.put(entry[:details] || %{}, "field", field)
        )

    {:error, {:invalid, field, rule}}
  end

  # The application × environment's, so a deployment there waits for an opening and an opening
  # for it; the person's, so their limits are counted once at a time.
  defp locked(application_id, environment_id, person_id) do
    _locked = lock("session:#{application_id}:#{environment_id}")
    _locked = lock("person:#{person_id}")
    :ok
  end

  defp locked_instance(%Resource{id: id}) do
    _locked = lock("resource:#{id}")
    :ok
  end

  defp lock(key),
    do: Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [@lock, key])

  @doc """
  Takes the lock opening and ending a session on `application_id` × `environment_id` take, in
  the caller's transaction. Opening and ending take `Ehos.Authority.lock_bindings/1` before it,
  and a deployment its own locks; nothing takes them after it, so none waits for another while
  holding what it needs.
  """
  @spec lock_application_environment(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def lock_application_environment(application_id, environment_id) do
    _locked = lock("session:#{application_id}:#{environment_id}")
    :ok
  end

  # The application's own binding there, which its deployment used: the instance and the schema
  # whose groups the session joins.
  defp instance(env, app) do
    case Resources.used_binding(env, app, "postgres") do
      nil -> {:error, :no_database}
      %{resource: %Resource{provider: "cloudnativepg"} = resource} -> {:ok, resource}
      %{resource: %Resource{}} -> {:error, :outside_installation}
    end
  end

  defp none_open(person, app, env) do
    if Repo.exists?(
         from s in Session,
           where:
             s.person_id == ^person.id and s.application_id == ^app.id and
               s.environment_id == ^env.id and is_nil(s.ended_at)
       ),
       do: {:error, :already_open},
       else: :ok
  end

  defp within_hour(person) do
    since = DateTime.add(DateTime.utc_now(), -3_600, :second)

    opened =
      Repo.aggregate(
        from(s in Session, where: s.person_id == ^person.id and s.opened_at > ^since),
        :count
      )

    if opened < @per_hour, do: :ok, else: {:error, :too_many_sessions}
  end

  # D-149: a session counts until its object is gone, whether it ended or not.
  defp room(%Resource{id: id, session_connections: share}) do
    counted =
      Repo.aggregate(
        from(s in Session, where: s.resource_id == ^id and is_nil(s.gone_at)),
        :count
      )

    if (counted + 1) * @connections_per_session <= share,
      do: :ok,
      else: {:error, :instance_full}
  end

  defp inserted(person, app, env, resource, asked) do
    now = DateTime.utc_now()

    Repo.insert!(%Session{
      person_id: person.id,
      application_id: app.id,
      environment_id: env.id,
      resource_id: resource.id,
      level: asked.level,
      role: role_name(),
      verifier: asked.verifier,
      public_key: asked.public_key,
      opened_at: now,
      expires_at: DateTime.add(now, min(asked.ttl, max_ttl() - @clock_margin), :second)
    })
  end

  defp role_name do
    suffix =
      for byte <- :binary.bin_to_list(:crypto.strong_rand_bytes(20)),
          into: "",
          do: <<Enum.at(@role_alphabet, rem(byte, 36))>>

    "ehos_s_" <> suffix
  end

  # The object is written once the decision has committed, outside its locks, so openings on one
  # instance write theirs at once and CloudNativePG takes them together (D-177). One the API
  # server refuses ends the session, recorded so, and moves the end of an object it may have
  # stored all the same, as after a timeout. A session ended while its object was written, as by
  # a deployment, has its object's end moved then, and is answered as ended.
  defp written({:ok, %Session{} = session}, app, env) do
    case create(session, app, env) do
      :ok -> still_open(Repo.get(Session, session.id) || session)
      {:error, describe} -> not_written(session, describe)
    end
  end

  defp written(refused, _app, _env), do: refused

  defp still_open(%Session{ended_at: %DateTime{}} = ended) do
    _moved = end_object(ended)
    {:error, :already_ended}
  end

  defp still_open(session), do: {:ok, session}

  defp not_written(session, describe) do
    case finish(session, :refused, Scope.governance(), %{"cluster" => describe}) do
      {:ok, ended} -> end_object(ended)
      {:error, :already_ended} -> :ok
    end

    {:error, :cluster_refused}
  end

  defp create(session, app, env) do
    spec = %{
      "application" => app.name,
      "environment" => env.name,
      "level" => Atom.to_string(session.level),
      "role" => session.role,
      "verifier" => session.verifier,
      "publicKey" => session.public_key,
      "end" => session.expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }

    case Cluster.current().create_session(Session.object_name(session), spec) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("Writing a session's object failed: #{Ehos.Cluster.describe(reason)}")
        {:error, Ehos.Cluster.describe(reason)}
    end
  end

  # Outside the lock and the transaction (D-171): one watch serves every request that waits.
  defp waited({:ok, %Session{} = session}, watch) do
    case Watch.await(watch, Session.object_name(session)) do
      :applied ->
        still_open(applied(session))

      {:ended, reason, message} ->
        _ended =
          finish(session, operator_end(reason, session), Scope.governance(), %{
            "operator_reason" => reason
          })

        {:error, {:session_refused, message}}

      :timeout ->
        _ended = finish(session, :not_applied, Scope.governance(), %{})
        {:error, :not_applied}

      :unavailable ->
        _ended = finish(session, :not_applied, Scope.governance(), %{})
        {:error, :ehos_unavailable}
    end
  end

  defp waited(refused, _watch), do: refused

  defp applied(%Session{id: id} = session) do
    now = DateTime.utc_now()

    _updated =
      Repo.update_all(
        from(s in Session, where: s.id == ^id and is_nil(s.applied_at) and is_nil(s.ended_at)),
        set: [applied_at: now, updated_at: now]
      )

    Repo.get(Session, id) || %{session | applied_at: now}
  end

  ## Reading

  @doc """
  The open sessions, opening ones among them, on `application` in `environment`, newest first:
  for whoever holds `ehos.role_binding.manage` there, every one; for anyone else, their own.
  """
  @spec list(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, [Session.t()]} | {:error, :forbidden | :not_found}
  def list(scope, application, environment) do
    given = given(application, environment, %{})

    with {:ok, app, env} <- found(scope, application, environment, "data.session.read", given) do
      at = {:application, app.id, env.id}
      principal = principal(scope)

      query =
        from s in Session,
          where: s.application_id == ^app.id and s.environment_id == ^env.id,
          where: is_nil(s.ended_at),
          order_by: [desc: s.opened_at]

      cond do
        Authority.allowed?(principal, @manage, at) ->
          {:ok, Repo.all(query)}

        match?(%Person{}, principal) and Authority.scopes(principal, @read) != [] ->
          {:ok, Repo.all(from s in query, where: s.person_id == ^principal.id)}

        true ->
          refused(scope, "data.session.read", capability: @manage, scope: at, details: given)
      end
    end
  end

  @doc "The person's own sessions that are open or opening, newest first."
  @spec mine(Scope.t() | nil) :: [Session.t()]
  def mine(%Scope{person: %Person{id: id}}) do
    Repo.all(
      from s in Session,
        where: s.person_id == ^id and is_nil(s.ended_at),
        order_by: [desc: s.opened_at],
        preload: [:application, :environment]
    )
  end

  def mine(_scope), do: []

  @doc """
  The session with `id`, for its person or whoever holds `ehos.role_binding.manage` at its
  application × environment, ended or not, with its application and environment.
  """
  @spec get(Scope.t() | nil, term()) :: {:ok, Session.t()} | {:error, :forbidden | :not_found}
  def get(scope, id) do
    with {:ok, session} <- session(id),
         :ok <- may_see(scope, session, "data.session.read") do
      {:ok, Repo.preload(session, [:application, :environment])}
    end
  end

  # Only the text form: Ecto.UUID.cast/1 also takes any 16 bytes as a UUID's raw form.
  defp session(id) when is_binary(id) and byte_size(id) == 36 do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Session{} = session <- Repo.get(Session, uuid) do
      {:ok, session}
    else
      _missing -> {:error, :not_found}
    end
  end

  defp session(_id), do: {:error, :not_found}

  defp may_see(scope, session, action) do
    principal = principal(scope)
    at = {:application, session.application_id, session.environment_id}

    cond do
      match?(%Person{}, principal) and principal.id == session.person_id -> :ok
      Authority.allowed?(principal, @manage, at) -> :ok
      true -> refused(scope, action, capability: @manage, scope: at, details: %{})
    end
  end

  ## Ending

  @doc """
  Ends the session with `id` now, for its person or whoever holds `ehos.role_binding.manage` at
  its application × environment: its row ends, its verifier is removed, the end is recorded as
  `data.session.end`, and its object's end moves to now, so the operator ends its role.
  """
  @spec end_session(Scope.t() | nil, term()) :: {:ok, Session.t()} | {:error, refusal()}
  def end_session(scope, id) do
    with {:ok, session} <- session(id),
         :ok <- may_see(scope, session, "data.session.end") do
      at = {:application, session.application_id, session.environment_id}
      entry = [capability: @manage, scope: at, subject_id: session.person_id, details: %{}]

      scope
      |> Audit.decide("data.session.end", entry, fn -> end_decided(scope, session) end,
        bounded: true
      )
      |> told_forbidden()
      |> tap(&ended_object/1)
    end
  end

  defp end_decided(scope, session) do
    :ok = Authority.lock_bindings(:shared)
    :ok = lock_application_environment(session.application_id, session.environment_id)

    with :ok <- may_still(scope, session),
         {:ok, ended} <- ended_row(session.id, :ended, principal(scope)) do
      {:ok, ended, details: end_details(ended, %{})}
    end
  end

  defp may_still(scope, session) do
    principal = principal(scope)
    at = {:application, session.application_id, session.environment_id}

    if (match?(%Person{}, principal) and principal.id == session.person_id) or
         Authority.allowed?(principal, @manage, at),
       do: :ok,
       else: {:error, :missing_capability}
  end

  # The row ends once: a row already ended is left as it is.
  defp ended_row(id, reason, by) do
    now = DateTime.utc_now()

    case Repo.update_all(
           from(s in Session, where: s.id == ^id and is_nil(s.ended_at), select: s),
           set: [
             ended_at: now,
             end_reason: reason,
             ended_by_id: by && by.id,
             verifier: nil,
             updated_at: now
           ]
         ) do
      {1, [ended]} -> {:ok, ended}
      {0, _none} -> {:error, :already_ended}
    end
  end

  defp end_details(session, more) do
    Map.merge(
      %{
        "role" => session.role,
        "reason" => Atom.to_string(session.end_reason),
        "ended_at" => DateTime.to_iso8601(session.ended_at)
      },
      more
    )
  end

  defp ended_object({:ok, %Session{} = session}), do: end_object(session)
  defp ended_object(_refused), do: :ok

  # The kind takes an end only earlier than it was: one past its expiry is left at its expiry.
  defp end_object(%Session{} = session) do
    at = Enum.min([session.ended_at || DateTime.utc_now(), session.expires_at], DateTime)

    case Cluster.current().end_session(Session.object_name(session), at) do
      :ok ->
        :ok

      {:error, reason} ->
        # The watch's next pass moves the object's end again (`reconcile/1`).
        Logger.warning(
          "Ending the session #{session.role}'s object failed: #{Ehos.Cluster.describe(reason)}"
        )
    end
  end

  @doc """
  Ends every open session on `application_id` × `environment_id` for a deployment there, the one
  with `deployment_id`, inside the deployment's decision and its transaction (D-149): each row
  ends as `:deployment`, recorded as `data.session.end` by `scope`. Nothing is written to the
  cluster here, inside a transaction that may roll back: the watch moves each ended row's object
  end at its next pass (`reconcile/2`), and the operator ends every session's role on the binding
  before the deployment's spec is applied, and refuses a new session until it is available
  (`Ehos.Operator.DeploymentController.SessionsFirst`).
  """
  @spec end_for_deployment(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def end_for_deployment(scope, application_id, environment_id, deployment_id) do
    :ok = lock_application_environment(application_id, environment_id)

    Repo.all(
      from s in Session,
        where:
          s.application_id == ^application_id and s.environment_id == ^environment_id and
            is_nil(s.ended_at)
    )
    |> Enum.each(&ended_for_deployment(&1, scope, deployment_id))
  end

  defp ended_for_deployment(session, scope, deployment_id) do
    at = {:application, session.application_id, session.environment_id}

    with {:ok, ended} <- ended_row(session.id, :deployment, nil) do
      _event =
        Audit.allowed!(scope, "data.session.end",
          scope: at,
          subject_id: session.person_id,
          details: end_details(ended, %{"deployment_id" => deployment_id})
        )

      :ok
    end
  end

  # A session ended by EHOS itself, not by a person's request: the wait, the operator, a
  # deployment. Recorded once, by whichever replica ends its row.
  defp finish(%Session{} = session, reason, scope, details) do
    at = {:application, session.application_id, session.environment_id}

    case Repo.transact(fn -> finished(session, reason, scope, at, details) end) do
      {:ok, ended} ->
        _ = if reason != :refused, do: end_object(ended)
        {:ok, ended}

      {:error, :already_ended} ->
        {:error, :already_ended}
    end
  end

  defp finished(session, reason, scope, at, details) do
    with {:ok, ended} <- ended_row(session.id, reason, nil) do
      _event =
        Audit.allowed!(scope, "data.session.end",
          scope: at,
          subject_id: session.person_id,
          details: end_details(ended, details)
        )

      {:ok, ended}
    end
  end

  ## What the cluster says

  @doc """
  Takes in what the operator reports in an `EhosSession`'s status: its role applied, its end
  applied, or its role dropped, whose object the governance plane then deletes. Called by
  `Ehos.DataAccess.Watch` for each change it sees; doing it twice changes nothing.
  """
  @spec observed(map()) :: :ok
  def observed(%{"metadata" => %{"name" => name}, "spec" => %{"role" => role}} = object)
      when is_binary(name) and is_binary(role) do
    case Repo.get_by(Session, role: role) do
      nil -> :ok
      session -> observed(session, object, conditions(object))
    end
  end

  def observed(_object), do: :ok

  defp observed(session, object, conditions) do
    session =
      if conditions["RoleApplied"]["status"] == "True" and is_nil(session.applied_at),
        do: applied(session),
        else: session

    _ended = observed_end(session, conditions["Ended"])
    _moved = moved_again(session, object)

    if conditions["RoleDropped"]["status"] == "True", do: deleted(session), else: :ok
  end

  defp observed_end(%Session{ended_at: nil} = session, %{"reason" => reason}) do
    finish(session, operator_end(reason, session), Scope.governance(), %{
      "operator_reason" => reason
    })
  end

  defp observed_end(_session, _ended), do: :ok

  # At its time it expired; before its role was applied the operator refused it; after, its role
  # was taken from it, as when its Secret was replaced or its role deleted.
  defp operator_end("Expired", _session), do: :expired
  defp operator_end("DeploymentRollingOut", _session), do: :deployment
  defp operator_end(_reason, %Session{applied_at: nil}), do: :refused
  defp operator_end(_reason, %Session{}), do: :gone

  # An ended row whose object still ends later: the move failed, and is made again.
  defp moved_again(%Session{ended_at: %DateTime{}} = session, %{"spec" => %{"end" => ends}}) do
    with {:ok, at, _offset} <- DateTime.from_iso8601(ends),
         true <- DateTime.diff(at, session.ended_at) > 1,
         true <- DateTime.compare(at, DateTime.utc_now()) == :gt do
      end_object(session)
    end
  end

  defp moved_again(_session, _object), do: :ok

  defp deleted(session) do
    case Cluster.current().delete_session(Session.object_name(session)) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Deleting the session #{session.role}'s object failed: #{Ehos.Cluster.describe(reason)}"
        )
    end
  end

  @doc """
  Takes in that the `EhosSession` named for `role` is gone: from then its session no longer
  counts in its instance's share (D-149). A session not ended by then is ended, recorded so.
  """
  @spec gone(String.t()) :: :ok
  def gone(role) when is_binary(role) do
    case Repo.get_by(Session, role: role) do
      nil -> :ok
      session -> gone_session(session)
    end
  end

  defp gone_session(%Session{gone_at: %DateTime{}}), do: :ok

  defp gone_session(session) do
    _ended =
      if is_nil(session.ended_at), do: finish(session, :gone, Scope.governance(), %{})

    now = DateTime.utc_now()

    _updated =
      Repo.update_all(from(s in Session, where: s.id == ^session.id and is_nil(s.gone_at)),
        set: [gone_at: now, updated_at: now]
      )

    :ok
  end

  @doc """
  Compares every `EhosSession` with the sessions EHOS keeps, as `objects` lists them: each object
  is `observed/1`; a session whose object is gone is `gone/1`; an object no session names is
  deleted, so the operator ends its role. A row or an object younger than a minute, at
  `listed_at`, when the list was taken, is left for the next pass, since a row commits before its
  object is written, and an object may outlive a create that timed out. Each of the watch's
  passes calls it.
  """
  @spec reconcile([map()], DateTime.t()) :: :ok
  def reconcile(objects, listed_at \\ DateTime.utc_now()) when is_list(objects) do
    # From when the list was taken: a session opened after it is never missing from it.
    settled = DateTime.add(listed_at, -@settle_seconds, :second)

    roles =
      for %{"spec" => %{"role" => role}} <- objects, is_binary(role), into: MapSet.new(), do: role

    known = known_roles(roles)

    Enum.each(objects, fn object ->
      role = get_in(object, ["spec", "role"])

      if MapSet.member?(known, role),
        do: observed(object),
        else: unknown_object(object, settled)
    end)

    Repo.all(
      from s in Session,
        where: is_nil(s.gone_at) and s.opened_at < ^settled,
        select: s.role
    )
    |> Enum.reject(&MapSet.member?(roles, &1))
    |> Enum.each(&gone/1)
  end

  defp known_roles(roles) do
    list = MapSet.to_list(roles)
    Repo.all(from(s in Session, where: s.role in ^list, select: s.role)) |> MapSet.new()
  end

  defp unknown_object(%{"metadata" => %{"name" => name} = metadata}, settled) do
    with {:ok, created, _offset} <- DateTime.from_iso8601(metadata["creationTimestamp"] || ""),
         :lt <- DateTime.compare(created, settled),
         false <- Map.has_key?(metadata, "deletionTimestamp") do
      Logger.info("Deleting the session object #{name}, which no session of EHOS names")
      _deleted = Cluster.current().delete_session(name)
    end

    :ok
  end

  defp unknown_object(_object, _settled), do: :ok

  defp conditions(object) do
    for %{"type" => type} = condition <- get_in(object, ["status", "conditions"]) || [],
        into: %{},
        do: {type, condition}
  end

  ## Shared

  defp given(application, environment, request) do
    %{
      "application" => Audit.given(application),
      "environment" => Audit.given(environment)
    }
    |> maybe_put("level", request["level"] && Audit.given(request["level"]))
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp principal(%Scope{} = scope), do: Scope.principal(scope)
  defp principal(nil), do: nil

  # D-145: a caller looping on what it may not do is refused all the same, unrecorded past its
  # bound.
  defp refused(scope, action, entry) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, :missing_capability, entry)

    {:error, :forbidden}
  end

  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result
end
